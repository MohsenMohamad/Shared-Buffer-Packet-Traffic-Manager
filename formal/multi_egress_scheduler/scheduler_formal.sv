module scheduler_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
    , parameter bit PARKED_WITNESS = 0,
      parameter int COVER_WITNESS = 0
) (
  input logic clk, rst_n, run_enable,
  input queue_publication_t publication,
  input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
  input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
  input logic [N_CELL-1:0] assigned_cells,
  input logic [N_TX-1:0] sink
);
  import tm_multi_fixed::*;
  import tm_scheduler_pkg::*;

  queue_publication_t published;
  queue_head_t [N_Q-1:0] head;
  logic running;
  logic [N_Q-1:0] active, visit_open;
  desc_count_t [N_Q-1:0] depth;
  queue_dispatch_t [N_TX-1:0] dispatched;
  queue_binding_t [N_TX-1:0] binding, active_owner, next_owner;
  tm_queue_pkg::selection_t [N_TX-1:0] select_head;
  logic [N_TX-1:0] bind_window;
  class_id_t [N_TX-1:0] cursor;
  deficit_t [N_Q-1:0] deficit;
  balance_t [N_Q-1:0] queue_balance;
  balance_t [N_TX-1:0] port_balance;
  tx_accept_t [N_TX-1:0] tx_accept;
  slot_control_t [N_TX-1:0][FRAME_SLOTS-1:0] slot_control;
  queue_binding_t [N_TX-1:0][FRAME_SLOTS-1:0] slot_capture, slots;
  slot_index_t [N_TX-1:0] active_index;
  beat_count_t [N_TX-1:0] remaining;

  tm_scheduler #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
    .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept, .publication,
    .published, .head, .active, .depth, .dispatched, .binding, .select_head, .running,
    .bind_window, .cursor, .visit_open, .deficit, .queue_balance, .port_balance,
    .slot_control, .slot_capture, .slots, .active_index, .active_owner, .next_owner, .remaining
  );

  logic sampled = 0;
  logic seen_reset_with_work = 0;
  logic [N_DESC-1:0] owned = '0;
  logic [N_DESC-1:0][N_CELL-1:0] owner_cells;
  logic [N_CELL-1:0] live_cells;
  logic [N_TX-1:0] active_present;
  logic [N_TX-1:0] retain = '0;
  class_id_t [N_TX-1:0] cursor_history = '0;
  logic [N_TX-1:0] retired;
  logic [N_TX-1:0] commits;

  function automatic logic legal_bucket(bucket_config_t cfg);
    return cfg.rate <= 20'h80000 &&
           (!cfg.enabled || (cfg.rate != 0 && cfg.capacity >= 16'(MAX_FRAME_BYTES)));
  endfunction

  function automatic balance_t update_balance(bucket_config_t cfg, balance_t old,
                                               logic charge, logic [15:0] length);
    logic [32:0] capacity_value = {1'b0, cfg.capacity, 16'b0};
    logic [32:0] expense = charge ? {1'b0, length, 16'b0} : 33'd0;
    logic [32:0] credit = {1'b0, old} + 33'(cfg.rate);
    if (!cfg.enabled) return old;
    return credit - expense > capacity_value ? capacity_value[31:0] : 32'(credit - expense);
  endfunction

  function automatic beat_count_t frame_beats(queue_binding_t frame);
    return frame.present ? beat_count_t'((17'(frame.metadata.length) + 17'd7) >> 3) : '0;
  endfunction

  always_comb begin
    live_cells = '0;
    for (int desc = 0; desc < N_DESC; desc++)
      if (owned[desc]) live_cells |= owner_cells[desc];
  end

  // Scoped bounded reproduction. The normal proof and covers leave these
  // legal caller inputs symbolic.
  if (PARKED_WITNESS) begin : g_parked_witness
    int unsigned edge_number = 0;
    always @(posedge clk) begin
      edge_number <= edge_number + 1;
      assume (rst_n == (edge_number >= 2));
      assume (run_enable == (edge_number >= 3));
      assume (sink == N_TX'(edge_number >= 7));
      assume (publication.present == (edge_number inside {[4:6]}));
      for (int qid = 0; qid < N_Q; qid++) begin
        assume (queue_config[qid].quantum == (qid == 0 ? 13'd4096 : 13'd192));
        assume (queue_config[qid].bucket.enabled == (qid == 0));
        assume (queue_config[qid].bucket.rate == 20'h10000);
        assume (queue_config[qid].bucket.capacity == 16'd192);
      end
      for (int lane = 0; lane < N_TX; lane++) begin
        assume (port_config[lane].mode == PURE_DRR);
        assume (port_config[lane].strict_class == 0);
        assume (port_config[lane].bucket == '0);
      end
      if (publication.present) begin
        assume (publication.qid == (edge_number == 6 ? qid_t'(3) : qid_t'(0)));
        assume (publication.desc == desc_id_t'(edge_number - 4));
        assume (publication.metadata.source == 0 && publication.metadata.tag_value == 0 &&
                publication.metadata.original_ecn == 0 && !publication.metadata.mark_request);
        assume (publication.metadata.length == (edge_number == 6 ? 16'd60 : 16'd192));
        assume (publication.metadata.first_cell == cell_id_t'(3 * (edge_number - 4)));
        assume (assigned_cells == (edge_number == 6 ? N_CELL'(64) :
                                   N_CELL'(7) << (3 * (edge_number - 4))));
      end
    end
  end

  if (COVER_WITNESS != 0) begin : g_cover_caller
    `include "scheduler_cover_caller.svh"
  end

  always @(posedge clk) begin
    sampled <= 1;
    if (!sampled) assume (!rst_n);
    if (sampled && $past(sampled) && $rose(rst_n)) assume (!$past(rst_n, 2));
    if (sampled && !$past(sampled)) assume (!rst_n);
    if (!rst_n) begin
      owned <= '0;
      if (sampled && $past(owned) != 0) seen_reset_with_work <= 1;
      a_reset_presence: assert (!running && !published.present &&
                                commits == '0 && active == '0 && active_present == '0);
    end else begin
      if (!running || !run_enable) assume (!publication.present);
      if (running && !run_enable) assume (owned == '0);
      a_publication: assert (published.present == publication.present);
      if (publication.present) begin
        assume (!owned[publication.desc]);
        assume (publication.metadata.length >= 16'd60 &&
                publication.metadata.length <= 16'(MAX_FRAME_BYTES));
        assume (int'(publication.metadata.cells) ==
                (int'(publication.metadata.length) + 63) / 64);
        assume (!publication.metadata.mark_request ||
                publication.metadata.original_ecn inside {2'b01, 2'b10});
        assume ((assigned_cells & live_cells) == '0 &&
                $countones(assigned_cells) == int'(publication.metadata.cells) &&
                assigned_cells[publication.metadata.first_cell]);
        owned[publication.desc] <= 1;
        owner_cells[publication.desc] <= assigned_cells;
        a_publication_record: assert (published == publication);
      end
      for (int lane = 0; lane < N_TX; lane++)
        if (retired[lane]) owned[active_owner[lane].desc] <= 0;
    end
    if (sampled && rst_n && $past(rst_n))
      a_run: assert (running == $past(run_enable));
  end

  if (COVER_WITNESS == 0)
    always @(posedge clk) c_multi: cover (rst_n && (&commits));

  if (COVER_WITNESS inside {0, 2})
    always @(posedge clk) c_restart: cover (rst_n && seen_reset_with_work && |commits);

  for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
    localparam int FIRST = lane * N_CLASS;
    wire actual_current = dut.scheduler.g_egress[lane].visits.current_valid;
    wire actual_park = dut.scheduler.g_egress[lane].visits.new_park;
    wire port_charge = dut.scheduler.g_egress[lane].port_bucket.charge;
    wire [15:0] port_length = dut.scheduler.g_egress[lane].port_bucket.length;
    logic expected_park;
    logic [N_CLASS-1:0] eligible;
    logic [N_CLASS-1:0] lower;
    class_id_t chosen, start_at, cursor_after;
    logic found, strict_wins, window_ok, chosen_fits, merged_empty, keep_after;
    logic [13:0] credit;
    qid_t chosen_q;
    queue_binding_t expected_bind;
    queue_binding_t expected_active, expected_next;
    beat_count_t expected_remaining;
    balance_t port_after;
    logic missed_last;
    class_id_t missed_class;
    logic saw_park;
    class_id_t parked_class;

    assign commits[lane] = binding[lane].present;
    assign active_present[lane] = active_owner[lane].present;
    assign tx_accept[lane].beat = rst_n && running && active_present[lane] && sink[lane];
    assign tx_accept[lane].frame_final = tx_accept[lane].beat && remaining[lane] == beat_count_t'(1);
    assign retired[lane] = tx_accept[lane].frame_final;
    assign window_ok = rst_n && running && !next_owner[lane].present &&
                       (!active_present[lane] || remaining[lane] <= beat_count_t'(16));

    for (genvar cls = 0; cls < N_CLASS; cls++) begin : g_class
      localparam int Q = FIRST + cls;
      assign eligible[cls] = head[Q].present &&
          (!queue_config[Q].bucket.enabled ||
           queue_balance[Q] >= {head[Q].metadata.length, 16'b0}) &&
          (!port_config[lane].bucket.enabled ||
           port_balance[lane] >= {head[Q].metadata.length, 16'b0});

      deficit_t deficit_after;
      logic visit_after;
      balance_t queue_after;
      logic visiting, charging;
      wire actual_charge = dut.scheduler.g_egress[lane].g_class[cls].queue_bucket.charge;
      wire [15:0] actual_length = dut.scheduler.g_egress[lane].g_class[cls].queue_bucket.length;
      wire actual_quantum = dut.scheduler.g_egress[lane].visits.quantum_events[cls];
      wire actual_debit = dut.scheduler.g_egress[lane].visits.debit_events[cls];
      assign visiting = window_ok && found && !strict_wins &&
                        port_config[lane].mode != PACKET_RR && chosen == class_id_t'(cls);
      assign charging = expected_bind.present && chosen == class_id_t'(cls);

      always_comb begin
        deficit_after = deficit[Q];
        visit_after = visit_open[Q];
        if (charging && merged_empty) begin
          deficit_after = '0;
          visit_after = 0;
        end else if (visiting) begin
          deficit_after = deficit_t'(credit - (charging ? 14'(head[Q].metadata.length) : 14'd0));
          visit_after = charging;
        end
        queue_after = queue_balance[Q];
        if (running)
          queue_after = update_balance(queue_config[Q].bucket, queue_balance[Q],
                                       charging, head[Q].metadata.length);
        else if (run_enable)
          queue_after = queue_config[Q].bucket.enabled ? {queue_config[Q].bucket.capacity, 16'b0} : '0;
      end

      always @(posedge clk) begin
        if (rst_n) begin
          assume (legal_bucket(queue_config[Q].bucket));
          assume (queue_config[Q].quantum inside {[13'd64:13'd4096]});
          if (sampled && running && $past(rst_n)) assume ($stable(queue_config[Q]));
          a_queue_shape: assert (active[Q] == head[Q].present && active[Q] == (depth[Q] != 0));
          if (head[Q].present) a_head_owned: assert (owned[head[Q].desc]);
          a_quantum_event: assert (actual_quantum == (visiting && !visit_open[Q]));
          a_deficit_debit: assert (actual_debit == (visiting && charging));
          a_queue_charge: assert (actual_charge == charging &&
                                 (!actual_charge || actual_length == head[Q].metadata.length));
          if (actual_charge && queue_config[Q].bucket.enabled)
            a_queue_no_underflow: assert (queue_balance[Q] >= {actual_length, 16'b0});
          if (sampled && $past(rst_n)) begin
            a_queue_refill: assert (queue_balance[Q] == $past(queue_after));
            a_visit: assert (visit_open[Q] == $past(visit_after));
            a_deficit: assert (deficit[Q] == $past(deficit_after));
          end
          a_deficit_bound: assert (int'(deficit[Q]) <= 4096 + MAX_FRAME_BYTES - 1);
          if (visiting) a_trial_credit: assert (int'(credit) <= 4096 + MAX_FRAME_BYTES - 1);
        end
      end
      if (COVER_WITNESS == 0)
        always @(posedge clk)
          c_replace: cover (rst_n && binding[lane].present && binding[lane].qid == qid_t'(Q) &&
                            depth[Q] == 1 && published.present && published.qid == qid_t'(Q));
    end

    always_comb begin
      lower = eligible;
      if (port_config[lane].mode == STRICT_DRR) lower[port_config[lane].strict_class] = 0;
      strict_wins = port_config[lane].mode == STRICT_DRR && eligible[port_config[lane].strict_class];
      start_at = cursor_history[lane];
      keep_after = retain[lane];
      expected_park = window_ok && !strict_wins && port_config[lane].mode != PACKET_RR &&
                      retain[lane] && !eligible[cursor_history[lane]];
      if (expected_park) begin
        start_at = cursor_history[lane] + class_id_t'(1);
        keep_after = 0;
      end
      cursor_after = start_at;
      found = strict_wins;
      chosen = strict_wins ? port_config[lane].strict_class : start_at;
      for (int offset = 0; offset < N_CLASS; offset++) begin
        automatic class_id_t cls = start_at + class_id_t'(offset);
        if (!found && lower[cls]) begin
          found = 1;
          chosen = cls;
        end
      end
      chosen_q = qid_t'(FIRST + int'(chosen));
      credit = 14'(deficit[chosen_q]) +
               (visit_open[chosen_q] ? 14'd0 : 14'(queue_config[chosen_q].quantum));
      chosen_fits = strict_wins || port_config[lane].mode == PACKET_RR ||
                    16'(credit) >= head[chosen_q].metadata.length;
      expected_bind = '0;
      if (window_ok && found && chosen_fits)
        expected_bind = '{1'b1, chosen_q, head[chosen_q].desc, head[chosen_q].metadata};
      merged_empty = expected_bind.present && depth[chosen_q] == 1 &&
                     !(published.present && published.qid == chosen_q);
      if (window_ok && found && !strict_wins) begin
        if (port_config[lane].mode == PACKET_RR) cursor_after = chosen + class_id_t'(1);
        else begin
          keep_after = expected_bind.present && !merged_empty;
          cursor_after = keep_after ? chosen : chosen + class_id_t'(1);
        end
      end

      expected_active = active_owner[lane].present ? active_owner[lane] : '0;
      expected_next = next_owner[lane].present ? next_owner[lane] : '0;
      expected_remaining = remaining[lane];
      if (retired[lane] || !active_present[lane]) begin
        expected_active = next_owner[lane].present ? next_owner[lane] : expected_bind;
        expected_next = '0;
        expected_remaining = frame_beats(expected_active);
      end else begin
        if (expected_bind.present) expected_next = expected_bind;
        if (tx_accept[lane].beat) expected_remaining = remaining[lane] - beat_count_t'(1);
      end
      port_after = port_balance[lane];
      if (running)
        port_after = update_balance(port_config[lane].bucket, port_balance[lane],
                                    expected_bind.present, expected_bind.metadata.length);
      else if (run_enable)
        port_after = port_config[lane].bucket.enabled ? {port_config[lane].bucket.capacity, 16'b0} : '0;
    end

    for (genvar bank = 0; bank < FRAME_SLOTS; bank++) begin : g_bank
      always @(posedge clk) if (rst_n) begin
        if (slot_control[lane][bank].write)
          a_slot_data: assert (slot_capture[lane][bank] == expected_bind &&
                               slot_control[lane][bank].destination == slot_index_t'(bank));
        a_slot_clear: assert (slot_control[lane][bank].clear ==
                              (retired[lane] && active_index[lane] == slot_index_t'(bank)));
      end
    end

    always @(posedge clk) begin
      if (!rst_n) begin
        retain[lane] <= 0;
        cursor_history[lane] <= '0;
        a_reset_visit: assert (!actual_current && !actual_park);
        missed_last <= 0;
        saw_park <= 0;
      end else begin
        assume (port_config[lane].mode inside {PURE_DRR, PACKET_RR, STRICT_DRR});
        assume (legal_bucket(port_config[lane].bucket));
        if (sampled && running && $past(rst_n)) assume ($stable(port_config[lane]));
        retain[lane] <= keep_after;
        cursor_history[lane] <= cursor_after;
        a_current_valid: assert (actual_current == retain[lane]);
        a_new_park: assert (actual_park == expected_park);
        if (window_ok && found && !chosen_fits && !binding[lane].present) begin
          missed_last <= 1;
          missed_class <= chosen;
        end
        if (actual_park) begin
          saw_park <= 1;
          parked_class <= cursor_history[lane];
        end
        a_port_charge: assert (port_charge == expected_bind.present &&
                              (!port_charge || port_length == expected_bind.metadata.length));
        if (port_charge && port_config[lane].bucket.enabled)
          a_port_no_underflow: assert (port_balance[lane] >= {port_length, 16'b0});
        a_window: assert (bind_window[lane] == window_ok);
        a_select: assert (select_head[lane].present == expected_bind.present &&
                          (!expected_bind.present || select_head[lane].traffic_class == chosen));
        a_dispatch: assert (dispatched[lane].present == expected_bind.present &&
                            (!expected_bind.present ||
                             {dispatched[lane].qid, dispatched[lane].desc} ==
                             {expected_bind.qid, expected_bind.desc}));
        a_binding: assert (binding[lane].present == expected_bind.present &&
                           (!expected_bind.present || binding[lane] == expected_bind));
        a_slot_count: assert ((int'(slot_control[lane][0].write) +
                               int'(slot_control[lane][1].write)) == int'(expected_bind.present));
        a_active_owner: assert (!active_present[lane] || owned[active_owner[lane].desc]);
        a_next_owner: assert (!next_owner[lane].present ||
                             (active_present[lane] && owned[next_owner[lane].desc] &&
                              next_owner[lane].desc != active_owner[lane].desc));
        if (sampled && $past(rst_n)) begin
          a_cursor: assert (cursor[lane] == $past(cursor_after));
          a_port_refill: assert (port_balance[lane] == $past(port_after));
          a_active_state: assert ((active_owner[lane].present ? active_owner[lane] : '0) ==
                                  $past(expected_active) && remaining[lane] == $past(expected_remaining));
          a_next_state: assert ((next_owner[lane].present ? next_owner[lane] : '0) ==
                                $past(expected_next));
        end
        if (sampled && !$past(rst_n))
          a_reset_state: assert (cursor[lane] == 0 && remaining[lane] == 0 && port_balance[lane] == 0);
      end
    end

    if (COVER_WITNESS == 0) begin : g_symbolic_covers
      always @(posedge clk) begin
        c_miss_dispatch: cover (rst_n && missed_last && binding[lane].present && chosen == missed_class);
        c_buckets: cover (rst_n && binding[lane].present && queue_config[chosen_q].bucket.enabled &&
                          port_config[lane].bucket.enabled);
        c_fallback: cover (rst_n && binding[lane].present && port_config[lane].mode == STRICT_DRR &&
                           class_id_t'(binding[lane].qid) != port_config[lane].strict_class &&
                           head[FIRST + int'(port_config[lane].strict_class)].present && !strict_wins);
        c_17_to_16: cover (sampled && rst_n && $past(rst_n) && $past(remaining[lane]) == 17 &&
                           remaining[lane] == 16 && bind_window[lane]);
      end
    end

    if (COVER_WITNESS == 0 || (COVER_WITNESS == 1 && lane == 0)) begin : g_park_cover
      always @(posedge clk)
        c_park_resume: cover (rst_n && saw_park && !retain[lane] && binding[lane].present &&
                              chosen == parked_class && visit_open[chosen_q]);
    end

    if (COVER_WITNESS == 0 || (COVER_WITNESS == 2 && lane == 0)) begin : g_slot_covers
      always @(posedge clk) begin
        c_retire_bind: cover (rst_n && retired[lane] && binding[lane].present);
        c_full_refill: cover (sampled && rst_n && active_present[lane] && next_owner[lane].present &&
                              port_balance[lane] > $past(port_balance[lane]));
      end
    end
  end
endmodule

module scheduler_bucket_formal (
  input logic clk, rst_n, running, start, charge,
  input tm_scheduler_pkg::bucket_config_t config_value,
  input tm_scheduler_pkg::frame_length_t length
);
  import tm_scheduler_pkg::*;
  balance_t balance;
  logic sampled = 0;
  logic [32:0] credited;
  logic [32:0] spent;
  logic [32:0] cap;
  balance_t settled;

  tm_token_bucket dut (.clk, .rst_n, .running, .start, .config_value, .charge, .length, .balance);
  assign cap = {1'b0, config_value.capacity, 16'b0};
  assign spent = charge ? {1'b0, length, 16'b0} : '0;
  assign credited = {1'b0, balance} + 33'(config_value.rate);
  always_comb begin
    settled = balance;
    if (start) settled = config_value.enabled ? cap[31:0] : '0;
    else if (running && config_value.enabled)
      settled = credited - spent > cap ? cap[31:0] : 32'(credited - spent);
  end
  always @(posedge clk) begin
    sampled <= 1;
    if (!sampled) assume (!rst_n);
    if (rst_n) begin
      assume (!(start && running));
      assume (config_value.rate <= 20'h80000);
      if (config_value.enabled)
        assume (config_value.rate != 0 && config_value.capacity >= 16'd192);
      if (charge) begin
        assume (running && length inside {[16'd60:16'd192]});
        if (config_value.enabled) assume ({1'b0, balance} >= spent);
      end
      if (sampled && $past(rst_n)) a_bucket_step: assert (balance == $past(settled));
      if (sampled && !$past(rst_n)) a_bucket_reset: assert (balance == 0);
    end
  end
endmodule
