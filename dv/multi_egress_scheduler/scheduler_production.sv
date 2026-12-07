module scheduler_production #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
) (scheduler_bus bus);
  import scheduler_types::*;
  import tm_scheduler_pkg::*;
  localparam int BANKS = FRAME_SLOTS;

  bit rst_n;
  bit run_request;
  bit initialized;
  int reset_samples;
  config_t configured;
  wire clk = bus.clk;
  wire run_enable = bus.request.control == START ||
                     (run_request && bus.request.control != STOP);
  queue_schedule_t [N_Q-1:0] queue_config;
  port_schedule_t [N_TX-1:0] port_config;
  tx_accept_t [N_TX-1:0] tx_accept;
  queue_publication_t publication, published;
  queue_head_t [N_Q-1:0] head;
  logic [N_Q-1:0] active, visit_open;
  desc_count_t [N_Q-1:0] depth;
  queue_dispatch_t [N_TX-1:0] dispatched;
  queue_binding_t [N_TX-1:0] binding, active_owner, next_owner;
  tm_queue_pkg::selection_t [N_TX-1:0] select_head;
  logic running;
  logic [N_TX-1:0] bind_window, take_beat, attempt, drained, park_only;
  class_id_t [N_TX-1:0] cursor;
  deficit_t [N_Q-1:0] deficit;
  balance_t [N_Q-1:0] queue_balance;
  balance_t [N_TX-1:0] port_balance;
  slot_control_t [N_TX-1:0][BANKS-1:0] slot_control;
  queue_binding_t [N_TX-1:0][BANKS-1:0] slot_capture, slots;
  slot_index_t [N_TX-1:0] active_index;
  beat_count_t [N_TX-1:0] remaining;
  bit [N_TX-1:0] continuing_visit;

  function automatic record_t expand(queue_binding_t frame);
    if (!frame.present) return '0;
    return '{1, 4'(frame.qid), 8'(frame.desc),
      '{2'(frame.metadata.source), frame.metadata.tag_value, 10'(frame.metadata.first_cell),
        11'(frame.metadata.cells), frame.metadata.length,
        frame.metadata.original_ecn, frame.metadata.mark_request}};
  endfunction

  function automatic bucket_config_t bucket_config(bucket_t bucket);
    return '{bucket.enabled, bucket.rate, bucket.capacity};
  endfunction

  // Assert local reset on the caller's half cycle. Release after the second
  // sampled reset edge, when every consumer has sampled reset asserted.
  initial forever begin
    @(negedge clk);
    #1;
    if (bus.valid && bus.request.control == LOCAL_RESET) begin
      rst_n = 0;
      @(posedge clk);
      reset_samples++;
      if (reset_samples == 2) begin
        #0.1 rst_n = 1;
        reset_samples = 0;
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run_request <= 0;
      initialized <= 0;
      configured <= default_policy(PROFILE);
    end else begin
      case (bus.request.control)
        INIT: initialized <= 1;
        CONFIGURE: configured <= bus.request.policy;
        START: run_request <= 1;
        STOP: run_request <= 0;
        default: ;
      endcase
    end
  end

  always_comb begin
    automatic record_t frame = bus.request.publication;
    publication = '{frame.present, qid_t'(frame.qid), desc_id_t'(frame.descriptor),
      '{rx_id_t'(frame.metadata.ingress), frame.metadata.tag, cell_id_t'(frame.metadata.first_cell),
        cell_count_t'(frame.metadata.cells), frame.metadata.bytes, frame.metadata.ecn,
        frame.metadata.mark}};
    for (int qid = 0; qid < N_Q; qid++)
      queue_config[qid] = '{configured.quantum[qid], bucket_config(configured.queue_bucket[qid])};

    for (int lane = 0; lane < N_TX; lane++) begin
      port_config[lane] = '{tm_multi_fixed::schedule_mode_t'(configured.mode[lane]),
                           configured.high_class[lane], bucket_config(configured.port_bucket[lane])};
      tx_accept[lane].beat = bus.request.offer[lane] && bus.request.ready[lane];
      tx_accept[lane].frame_final = tx_accept[lane].beat && remaining[lane] == beat_count_t'(1);
    end
  end

`ifdef SCHEDULER_MODELED_QUEUE
  // This caller implements only the publication/pop protocol. The
  // scoreboard has a separate FIFO and never consumes these transitions.
  queue_head_t caller_fifo[N_Q][N_DESC];
  logic append;
  assign append = rst_n && running && publication.present;
  always_comb begin
    published = publication;
    published.present = append;
  end
  for (genvar qid = 0; qid < N_Q; qid++) begin : g_caller_queue
    localparam int LANE = qid / N_CLASS;
    wire push = append && publication.qid == qid_t'(qid);
    wire pop = binding[LANE].present && binding[LANE].qid == qid_t'(qid);
    assign active[qid] = rst_n && depth[qid] != 0;
    assign head[qid] = active[qid] ? caller_fifo[qid][0] : '0;
    always @(posedge clk or negedge rst_n) begin
      if (!rst_n) depth[qid] <= '0;
      else if (push || pop) begin
        if (pop)
          for (int entry = 0; entry < N_DESC-1; entry++)
            if (entry + 1 < int'(depth[qid]))
              caller_fifo[qid][entry] <= caller_fifo[qid][entry + 1];
        if (push)
          caller_fifo[qid][int'(depth[qid]) - int'(pop)] <=
              '{1, publication.desc, publication.metadata};
        depth[qid] <= desc_count_t'(int'(depth[qid]) + int'(push) - int'(pop));
      end
    end
  end
  for (genvar lane = 0; lane < N_TX; lane++) begin : g_caller_pop
    wire [Q_ID_W-1:0] qid = {tx_id_t'(lane), select_head[lane].traffic_class};
    assign binding[lane] = '{select_head[lane].present && head[qid].present,
                            qid, head[qid].desc, head[qid].metadata};
    assign dispatched[lane] = '{binding[lane].present, qid, binding[lane].desc};
  end

  tm_scheduler_core #(.PROFILE(PROFILE)) dut (
    .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept,
    .append_present(published.present), .append_qid(published.qid),
    .head, .active, .depth, .binding, .select_head, .running, .bind_window,
    .cursor, .visit_open, .deficit, .queue_balance, .port_balance,
    .slot_control, .slot_capture, .slots, .active_index, .active_owner, .next_owner, .remaining
  );
`define SCHEDULER_CORE dut
`else
  tm_scheduler #(.PROFILE(PROFILE)) dut (
    .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept, .publication,
    .published, .head, .active, .depth, .dispatched, .binding, .select_head, .running,
    .bind_window, .cursor, .visit_open, .deficit, .queue_balance, .port_balance,
    .slot_control, .slot_capture, .slots, .active_index, .active_owner, .next_owner, .remaining
  );
`define SCHEDULER_CORE dut.scheduler
`endif

  for (genvar lane = 0; lane < N_TX; lane++) begin : g_probe
    assign take_beat[lane] = `SCHEDULER_CORE.g_egress[lane].frames.take_beat;
    assign attempt[lane] = `SCHEDULER_CORE.g_egress[lane].drr_attempt;
    assign drained[lane] = `SCHEDULER_CORE.g_egress[lane].drained;
    assign park_only[lane] = `SCHEDULER_CORE.g_egress[lane].visits.park_only;
    // A continuation is architectural history, sampled from the actual
    // controls that established it. The DUT stores open visits and cursor.
    always_ff @(posedge clk or negedge rst_n) begin
      if (!rst_n) continuing_visit[lane] <= 0;
      else if (attempt[lane]) continuing_visit[lane] <= binding[lane].present && !drained[lane];
      else if (park_only[lane]) continuing_visit[lane] <= 0;
    end
  end
`undef SCHEDULER_CORE

  always_comb begin
    bus.actions = '0;
    bus.settled = '0;
    bus.slot_ops = '0;
    bus.banks = '0;
    bus.physical_writes = '0;
    bus.selected = '0;
    bus.active_bank = LANES'(active_index);
    bus.window = LANES'(bind_window);
    bus.settled.initialized = initialized;
    bus.settled.run = running;
    bus.settled.retained = LANES'(continuing_visit);
    bus.actions.appended = expand(published);
    for (int qid = 0; qid < N_Q; qid++) begin
      bus.settled.head[qid] = expand('{head[qid].present, qid_t'(qid), head[qid].desc,
                                      head[qid].metadata});
      bus.settled.depth[qid] = 9'(depth[qid]);
      bus.settled.active[qid] = active[qid];
      bus.settled.visit_open[qid] = visit_open[qid];
      bus.settled.deficit[qid] = 13'(deficit[qid]);
      bus.settled.queue_balance[qid] = queue_balance[qid];
    end
    for (int lane = 0; lane < N_TX; lane++) begin
      if (select_head[lane].present)
        bus.selected[lane] = '{1, 4'(lane * CLASSES + int'(select_head[lane].traffic_class))};
      bus.actions.binding[lane] = expand(binding[lane]);
      if (dispatched[lane].present)
        bus.actions.popped[lane] = '{1, 4'(dispatched[lane].qid), 8'(dispatched[lane].desc)};
      if (take_beat[lane])
        bus.actions.accepted[lane] = '{1, slot_control[lane][active_index[lane]].clear,
                                      8'(active_owner[lane].desc)};
      bus.settled.cursor[lane] = cursor[lane];
      bus.settled.port_balance[lane] = port_balance[lane];
      bus.settled.current[lane] = '{expand(active_owner[lane]), 8'(remaining[lane])};
      bus.settled.successor[lane] = expand(next_owner[lane]);
      for (int bank = 0; bank < BANKS; bank++) begin
        bus.slot_ops[lane][bank] = '{slot_control[lane][bank].clear,
                                    slot_control[lane][bank].write,
                                    slot_control[lane][bank].destination};
        bus.banks[lane][bank] = expand(slots[lane][bank]);
        if (slot_control[lane][bank].write)
          bus.physical_writes[lane][bank] = expand(slot_capture[lane][bank]);
      end
    end
  end
endmodule
