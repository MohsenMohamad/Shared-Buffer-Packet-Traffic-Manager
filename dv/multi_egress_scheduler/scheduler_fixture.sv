// Standalone preparation signal source. It uses descriptor links and masked
// selection, independently of the scoreboard's queues and transition code.
module scheduler_fixture #(parameter int PROFILE = 0)(scheduler_bus bus);
  import scheduler_types::*;
  localparam int PORTS = egress_count(PROFILE);
  record_t records[DESCRIPTORS];
  bit [7:0] links[DESCRIPTORS];
  bit [7:0] tails[QUEUES];
  state_t stored;
  config_t setup;
  state_t pending;
  sampled_t actions;
  slot_writes_t captures;
  bit [LANES-1:0] stored_active_bank;
  bit [LANES-1:0] pending_active_bank;
  bit fired;

  function automatic logic [31:0] start_balance(bucket_t bucket);
    return bucket.enabled ? {bucket.capacity, 16'b0} : 0;
  endfunction

  function automatic logic [31:0] accrue(bucket_t bucket, logic [31:0] old_balance,
                                          int unsigned bytes);
    logic [32:0] wide_balance = {1'b0, old_balance} - (33'(bytes) << 16) +
                                {13'b0, bucket.rate};
    if (!bucket.enabled) return 0;
    if (wide_balance >= {1'b0, bucket.capacity, 16'b0}) return start_balance(bucket);
    return wide_balance[31:0];
  endfunction

  function automatic bit [3:0] eligible_mask(int lane, bit after_refill);
    bit [3:0] mask = 0;
    record_t head;
    logic [31:0] q_balance;
    logic [31:0] p_balance;
    int qid;
    for (int c = 0; c < CLASSES; c++) begin
      qid = lane * CLASSES + c;
      head = stored.head[qid];
      q_balance = stored.queue_balance[qid];
      p_balance = stored.port_balance[lane];
      if (after_refill) begin
        q_balance = accrue(setup.queue_bucket[qid], q_balance, 0);
        p_balance = accrue(setup.port_bucket[lane], p_balance, 0);
      end
      mask[c] = head.present &&
                (!setup.queue_bucket[qid].enabled || q_balance >= {head.metadata.bytes, 16'b0}) &&
                (!setup.port_bucket[lane].enabled || p_balance >= {head.metadata.bytes, 16'b0});
    end
    return mask;
  endfunction

  function automatic int first_in_rotation(bit [3:0] mask, int cursor);
    bit [7:0] doubled = {mask, mask} >> cursor;
    casez (doubled[3:0])
      4'b???1: return cursor & 3;
      4'b??10: return (cursor + 1) & 3;
      4'b?100: return (cursor + 2) & 3;
      4'b1000: return (cursor + 3) & 3;
      default: return -1;
    endcase
  endfunction

  function automatic record_t select_head(int lane, record_t publication);
    bit [3:0] mask = eligible_mask(lane, 0);
    int cursor;
    int selection;
    int qid;
    int credit;
    record_t head;
    bit had_visit;
    if (stored.successor[lane].present || stored.current[lane].remaining > 16) return '0;
    if (setup.mode[lane] == STRICT_DRR && mask[setup.high_class[lane]])
      return stored.head[lane * CLASSES + int'(setup.high_class[lane])];

    cursor = int'(stored.cursor[lane]);
    if (setup.mode[lane] != RR && stored.retained[lane] && !mask[cursor]) begin
      cursor = (cursor + 1) & 3;
      pending.cursor[lane] = 2'(cursor);
      pending.retained[lane] = 0;
    end
    selection = first_in_rotation(mask, cursor);
    if (selection == -1) return '0;
    qid = lane * CLASSES + selection;
    head = stored.head[qid];
    pending.cursor[lane] = 2'(selection + 1);
    if (setup.mode[lane] == RR) return head;

    had_visit = stored.visit_open[qid];
    credit = int'(stored.deficit[qid]) + (had_visit ? 0 : int'(setup.quantum[qid]));
    pending.retained[lane] = 0;
    pending.visit_open[qid] = 0;
    if (credit < int'(head.metadata.bytes)) begin
      pending.deficit[qid] = 13'(credit);
      return '0;
    end
    pending.deficit[qid] = 0;
    if (stored.depth[qid] != 1 || (publication.present && publication.qid == 4'(qid))) begin
      pending.retained[lane] = 1;
      pending.visit_open[qid] = 1;
      pending.deficit[qid] = 13'(credit - int'(head.metadata.bytes));
      pending.cursor[lane] = 2'(selection);
    end
    return head;
  endfunction

  task automatic dequeue(int lane, record_t head);
    int qid = int'(head.qid);
    actions.popped[lane] = '{1, head.qid, head.descriptor};
    actions.binding[lane] = head;
    pending.depth[qid]--;
    if (pending.depth[qid] == 0) pending.head[qid] = '0;
    else pending.head[qid] = records[links[head.descriptor]];
  endtask

  task automatic enqueue(record_t publication);
    int qid = int'(publication.qid);
    int descriptor = int'(publication.descriptor);
    if (!publication.present) return;
    actions.appended = publication;
    records[descriptor] = publication;
    if (pending.depth[qid] == 0) pending.head[qid] = publication;
    else links[tails[qid]] = publication.descriptor;
    tails[qid] = publication.descriptor;
    pending.depth[qid]++;
  endtask

  task automatic service_slots(int lane, record_t binding, bit accept);
    record_t promoted;
    bit destination = stored_active_bank[lane];
    if (binding.present) begin
      // Even lanes replace a retiring active register. Odd lanes use the
      // other bank and rotate ownership. Both paths emit a single write.
      if (stored.current[lane].record.present &&
          !(accept && stored.current[lane].remaining == 1 && lane % 2 == 0))
        destination = !destination;
      captures[lane][destination] = binding;
      pending.successor[lane] = binding;
    end
    if (accept) begin
      actions.accepted[lane] = '{1, stored.current[lane].remaining == 1,
                                  stored.current[lane].record.descriptor};
      pending.current[lane].remaining--;
    end
    if (pending.current[lane].remaining == 0) begin
      promoted = pending.successor[lane];
      pending.current[lane] = '{promoted, 8'(frame_beats(promoted))};
      pending.successor[lane] = '0;
      if (actions.accepted[lane].final_beat) begin
        actions.promoted[lane] = promoted;
        if (stored.successor[lane].present) pending_active_bank[lane] = !stored_active_bank[lane];
        else if (binding.present) pending_active_bank[lane] = destination;
      end
    end
  endtask

  task automatic run_edge(request_t request);
    record_t binding;
    int bytes;
    for (int lane = 0; lane < PORTS; lane++) begin
      binding = select_head(lane, request.publication);
      if (binding.present) dequeue(lane, binding);
      service_slots(lane, binding, request.offer[lane] && request.ready[lane]);
      bytes = binding.present ? int'(binding.metadata.bytes) : 0;
      pending.port_balance[lane] = accrue(setup.port_bucket[lane], stored.port_balance[lane], bytes);
      for (int c = 0; c < CLASSES; c++) begin
        int qid = lane * CLASSES + c;
        pending.queue_balance[qid] = accrue(setup.queue_bucket[qid],
                                            stored.queue_balance[qid],
                                            binding.qid == 4'(qid) ? bytes : 0);
      end
    end
    enqueue(request.publication);
    for (int qid = 0; qid < PORTS * CLASSES; qid++)
      pending.active[qid] = pending.depth[qid] != 0;
  endtask

  task automatic calculate(request_t request);
    actions = '0;
    captures = '0;
    pending = stored;
    pending_active_bank = stored_active_bank;
    case (request.control)
      LOCAL_RESET: begin
        pending = '0;
        pending_active_bank = '0;
        setup = default_policy(PROFILE);
      end
      INIT: pending.initialized = 1;
      CONFIGURE: setup = request.policy;
      START: begin
        pending.run = 1;
        for (int lane = 0; lane < PORTS; lane++)
          pending.port_balance[lane] = start_balance(setup.port_bucket[lane]);
        for (int qid = 0; qid < PORTS * CLASSES; qid++)
          pending.queue_balance[qid] = start_balance(setup.queue_bucket[qid]);
      end
      STOP: pending.run = 0;
      HOLD: if (stored.run) run_edge(request);
      default: ;
    endcase
  endtask

  // Each fault changes one sampled fact. The underlying fixture continues
  // along the legal neighboring trace so a second symptom cannot qualify it.
  task automatic corrupt(fault_t fault, request_t request,
                          ref sampled_t pins, ref slot_writes_t writes,
                          ref state_t settled);
    record_t bound = actions.binding[0];
    bit [3:0] eligible = eligible_mask(0, 0);
    int qid = int'(bound.qid);
    bit opportunity = !stored.successor[0].present && stored.current[0].remaining <= 16;
    bit [31:0] debit = {bound.metadata.bytes, 16'b0};
    fired = 0;
    case (fault)
      WRONG_RR: if (bound.present && setup.mode[0] == RR && stored.cursor[0] == 3 &&
                    qid == 0 && eligible[1]) begin
        pins.popped[0].qid = 1;
        fired = 1;
      end
      BEAT_CREDIT: if (bound.present && setup.mode[0] == DRR && pending.visit_open[qid]) begin
        settled.deficit[qid] += 13'(int'(bound.metadata.bytes) - frame_beats(bound));
        fired = 1;
      end
      EXTRA_QUANTUM: if (bound.present && setup.mode[0] != RR &&
                          stored.visit_open[qid] && !stored.retained[0] &&
                          pending.visit_open[qid]) begin
        settled.deficit[qid] += setup.quantum[qid];
        fired = 1;
      end
      CLEAR_REPLACEMENT: if (bound.present && setup.mode[0] == DRR &&
                              stored.depth[qid] == 1 && request.publication.present &&
                              request.publication.qid == 4'(qid) && pending.deficit[qid] != 0) begin
        settled.deficit[qid] = 0;
        fired = 1;
      end
      POST_REFILL: if (opportunity && !bound.present && eligible == 0 &&
                      eligible_mask(0, 1) != 0) begin
        pins.binding[0] = stored.head[first_in_rotation(eligible_mask(0, 1), 0)];
        fired = 1;
      end
      OMIT_DEBIT: if (bound.present && setup.port_bucket[0].enabled) begin
        settled.port_balance[0] = accrue(setup.port_bucket[0], stored.port_balance[0], 0);
        fired = 1;
      end
      LATE_DEBIT: if (!bound.present && actions.accepted[0].final_beat &&
                      setup.port_bucket[0].enabled) begin
        settled.port_balance[0] -= {stored.current[0].record.metadata.bytes, 16'b0};
        fired = 1;
      end
      DOUBLE_DEBIT: if (bound.present && setup.port_bucket[0].enabled &&
                         settled.port_balance[0] >= debit) begin
        settled.port_balance[0] -= debit;
        fired = 1;
      end
      LOSE_CARRY: if (!bound.present && setup.port_bucket[0].enabled &&
                      ({1'b0, stored.port_balance[0]} + {13'b0, setup.port_bucket[0].rate}
                       >= 33'h1_0000_0000)) begin
        settled.port_balance[0] = stored.port_balance[0] + {12'b0, setup.port_bucket[0].rate};
        fired = 1;
      end
      EARLY_BIND: if (stored.current[0].remaining == 17 && !stored.successor[0].present &&
                      request.offer[0] && request.ready[0] && eligible != 0) begin
        pins.binding[0] = stored.head[first_in_rotation(eligible, 0)];
        fired = 1;
      end
      TENTATIVE_DEBIT: if (stored.current[0].remaining == 17 && eligible != 0 &&
                            setup.port_bucket[0].enabled && !bound.present) begin
        settled.port_balance[0] -= {stored.head[first_in_rotation(eligible, 0)].metadata.bytes, 16'b0};
        fired = 1;
      end
      REPLACE_SUCCESSOR: if (stored.successor[0].present && pending.successor[0].present &&
                              setup.mode[0] == STRICT_DRR &&
                              eligible[setup.high_class[0]]) begin
        settled.successor[0] = stored.head[setup.high_class[0]];
        fired = 1;
      end
      CROSS_LANE: if (bound.present && !actions.binding[1].present) begin
        pins.binding[1] = bound;
        fired = 1;
      end
      OMIT_LAST_BIND: if (bound.present && stored.depth[qid] == 1 &&
                          !request.publication.present) begin
        pins.binding[0] = '0;
        fired = 1;
      end
      STALE_RESET: if (request.control == LOCAL_RESET && stored.current[0].record.present) begin
        settled.current[0] = stored.current[0];
        fired = 1;
      end
      CLEAR_IDLE_CURSOR: if (request.control == CONFIGURE && !stored.run &&
                            stored.cursor[1] != 0) begin
        settled.cursor[1] = 0;
        fired = 1;
      end
      DUPLICATE_SLOT_WRITE: if (bound.present && actions.accepted[0].final_beat &&
                                !stored.successor[0].present) begin
        writes[0][!pending_active_bank[0]] = bound;
        fired = 1;
      end
      default: ;
    endcase
  endtask

  initial forever begin
    sampled_t pins;
    slot_writes_t write_pins;
    state_t state_pins;
    @(negedge bus.clk);
    #1;
    if (bus.valid) begin
      calculate(bus.request);
      pins = actions;
      state_pins = pending;
      write_pins = captures;
      corrupt(bus.fault, bus.request, pins, write_pins, state_pins);
      bus.actions = pins;
      bus.physical_writes = write_pins;
      bus.triggered = fired;
      if (bus.request.control == LOCAL_RESET) bus.settled = state_pins;
      @(posedge bus.clk);
      bus.settled <= state_pins;
      bus.active_bank <= pending_active_bank;
      stored = pending;
      stored_active_bank = pending_active_bank;
    end
  end
endmodule
