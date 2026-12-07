function automatic string expected_alarm(fault_t fault);
  case (fault)
    WRONG_RR: return "DISPATCH";
    BEAT_CREDIT, EXTRA_QUANTUM, CLEAR_REPLACEMENT: return "DEFICIT";
    POST_REFILL, EARLY_BIND, CROSS_LANE, OMIT_LAST_BIND: return "BINDING";
    OMIT_DEBIT, LATE_DEBIT, DOUBLE_DEBIT, LOSE_CARRY, TENTATIVE_DEBIT: return "PORT_BALANCE";
    REPLACE_SUCCESSOR: return "SUCCESSOR";
    STALE_RESET: return "RESET_STATE";
    CLEAR_IDLE_CURSOR: return "CURSOR";
    DUPLICATE_SLOT_WRITE: return "SLOT_WRITE_COUNT";
    default: return "";
  endcase
endfunction

class scheduler_scoreboard extends uvm_subscriber #(scheduler_edge);
  scheduler_model model;
  scheduler_coverage coverage_state;
  trace_t latest;
  int trace_out;
  int replay_in;
  int unsigned edge_count;
  int unsigned run_edges;
  int unsigned bind_count;
  int unsigned final_count;
  int profile;
  int lanes;
  int qualified[fault_t];

  longint unsigned bound_bytes[QUEUES];
  longint unsigned delivered_bytes[QUEUES];
  longint unsigned queue_debt[QUEUES];
  longint unsigned port_debt[LANES];

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void select_profile(int chosen_profile);
    profile = chosen_profile;
    lanes = egress_count(profile);
    model = new(profile);
    coverage_state = new(profile);
  endfunction

  function void trace_open(string capture, string replay);
    trace_out = $fopen(capture, "w");
    if (trace_out == 0) `uvm_fatal("TRACE", "Cannot open capture")
    if (replay != "") begin
      replay_in = $fopen(replay, "r");
      if (replay_in == 0) `uvm_fatal("REPLAY", "Cannot open baseline")
    end
  endfunction

  function automatic string compare(sampled_t expected, trace_t txn);
    sampled_t actual = txn.observed;
    if (txn.request.control == LOCAL_RESET && !txn.async_quiet) return "ASYNC_PRESENCE";
    if (actual.appended !== expected.appended) return "APPEND";
    if (actual.popped !== expected.popped) return "DISPATCH";
    if (actual.binding !== expected.binding) return "BINDING";
    for (int lane = 0; lane < LANES; lane++)
      if (txn.physical_writes[lane][0].present && txn.physical_writes[lane][1].present)
        return "SLOT_WRITE_COUNT";
    if (actual.slot_write !== expected.slot_write) return "SLOT_CAPTURE";
    if (actual.accepted !== expected.accepted) return "ACCEPT";
    if (actual.promoted !== expected.promoted) return "PROMOTE";
    if (txn.request.control == LOCAL_RESET && actual.settled !== expected.settled)
      return "RESET_STATE";
    if (actual.settled.head !== expected.settled.head) return "HEAD";
    if (actual.settled.depth !== expected.settled.depth) return "DEPTH";
    if (actual.settled.active !== expected.settled.active) return "ACTIVE";
    if (actual.settled.deficit !== expected.settled.deficit) return "DEFICIT";
    if (actual.settled.cursor !== expected.settled.cursor) return "CURSOR";
    if (actual.settled.visit_open !== expected.settled.visit_open ||
        actual.settled.retained !== expected.settled.retained) return "VISIT";
    if (expected.settled.run) begin
      if (actual.settled.queue_balance !== expected.settled.queue_balance) return "QUEUE_BALANCE";
      if (actual.settled.port_balance !== expected.settled.port_balance) return "PORT_BALANCE";
    end
    if (actual.settled.current !== expected.settled.current) return "CURRENT";
    if (actual.settled.successor !== expected.settled.successor) return "SUCCESSOR";
    for (int lane = 0; lane < lanes; lane++) begin
      record_t capture = actual.slot_write[lane];
      bit bank = txn.active_bank_after[lane];
      if (capture.present) begin
        if (actual.settled.current[lane].record != capture) bank = !bank;
        if (txn.physical_writes[lane][bank] != capture) return "SLOT_WRITE_OWNER";
      end
    end
    if (actual.settled.run !== expected.settled.run ||
        actual.settled.initialized !== expected.settled.initialized) return "CONTROL_STATE";
    return "";
  endfunction

  // A debt regulator bounds bytes bound over every interval, independently
  // of the modeled balances. Refill between edges reduces accumulated debt.
  function automatic longint unsigned debt_after(bucket_t setup, longint unsigned debt,
                                                longint unsigned bound);
    if (!setup.enabled) return 0;
    return (debt > longint'(setup.rate) ? debt - longint'(setup.rate) : 0) + bound * UNIT;
  endfunction

  function automatic int bytes_pending(slot_t slot);
    if (!slot.record.present) return 0;
    return int'(slot.record.metadata.bytes) -
           (frame_beats(slot.record) - int'(slot.remaining)) * 8;
  endfunction

  function automatic void account(trace_t txn, state_t old);
    sampled_t actual = txn.observed;
    longint unsigned pending[QUEUES];
    int qid;
    if (txn.request.control inside {LOCAL_RESET, START}) begin
      foreach (bound_bytes[q]) begin
        bound_bytes[q] = 0;
        delivered_bytes[q] = 0;
        queue_debt[q] = 0;
      end
      foreach (port_debt[lane]) port_debt[lane] = 0;
    end
    if (!old.run || txn.request.control != HOLD) return;
    run_edges++;
    foreach (pending[q]) pending[q] = 0;
    for (int lane = 0; lane < lanes; lane++) begin
      record_t binding = actual.binding[lane];
      record_t successor = actual.settled.successor[lane];
      slot_t current_slot = actual.settled.current[lane];
      longint unsigned bytes = binding.present ? longint'(binding.metadata.bytes) : 0;
      if (binding.present) begin
        bind_count++;
        bound_bytes[binding.qid] += bytes;
      end
      if (actual.accepted[lane].present) begin
        qid = int'(old.current[lane].record.qid);
        if (actual.accepted[lane].final_beat) begin
          final_count++;
          delivered_bytes[qid] += longint'(bytes_pending(old.current[lane]));
        end else delivered_bytes[qid] += 8;
      end
      if (current_slot.record.present)
        pending[current_slot.record.qid] += longint'(bytes_pending(current_slot));
      if (successor.present) pending[successor.qid] += longint'(successor.metadata.bytes);
      port_debt[lane] = debt_after(model.policy.port_bucket[lane], port_debt[lane], bytes);
      if (port_debt[lane] > longint'(model.policy.port_bucket[lane].capacity) * UNIT)
        `uvm_fatal("PORT_ENVELOPE", $sformatf("edge %0d lane %0d", txn.serial, lane))
      for (int c = 0; c < CLASSES; c++) begin
        qid = lane * CLASSES + c;
        queue_debt[qid] = debt_after(model.policy.queue_bucket[qid], queue_debt[qid],
                                    binding.qid == 4'(qid) ? bytes : 0);
        if (queue_debt[qid] > longint'(model.policy.queue_bucket[qid].capacity) * UNIT)
          `uvm_fatal("QUEUE_ENVELOPE", $sformatf("edge %0d queue %0d", txn.serial, qid))
      end
    end
    for (int q = 0; q < lanes * CLASSES; q++)
      if (bound_bytes[q] != delivered_bytes[q] + pending[q])
        `uvm_fatal("BYTE_CONSERVATION", $sformatf("edge %0d queue %0d", txn.serial, q))
  endfunction

  virtual function void write(scheduler_edge item);
    trace_t txn = item.sample;
    state_t old = model.state;
    trace_t replay;
    sampled_t expected;
    string alarm;

    $fdisplay(trace_out, "%h", txn);
    if (txn.serial != edge_count)
      `uvm_fatal("EDGE_SEQUENCE", $sformatf("got %0d expected %0d", txn.serial, edge_count))
    if (replay_in != 0 && ($fscanf(replay_in, "%h", replay) != 1 || txn !== replay))
      `uvm_fatal("REPLAY", $sformatf("normalized edge %0d differs or is missing", txn.serial))
    edge_count++;
    alarm = model.step(txn.request, expected);
    if (alarm != "")
      `uvm_fatal(alarm, $sformatf("illegal caller or model state at edge %0d", txn.serial))
    alarm = compare(expected, txn);
    if (txn.fault != CLEAN) begin
      if (!txn.triggered || alarm != expected_alarm(txn.fault))
        `uvm_fatal("DETECTOR", $sformatf("%s edge %0d trigger=%0d expected=%s got=%s",
                   txn.fault.name(), txn.serial, txn.triggered, expected_alarm(txn.fault), alarm))
      qualified[txn.fault]++;
      $display("DETECTOR_PASS fault=%s edge=%0d alarm=%s", txn.fault.name(), txn.serial, alarm);
      // Account the legal edge after restoring the one corrupted observation.
      txn.observed = expected;
      latest = txn;
      account(txn, old);
      return;
    end
    if (alarm != "") begin
      $display("EDGE_MISMATCH edge=%0d expected=%h observed=%h", txn.serial, expected, txn.observed);
      `uvm_fatal(alarm, $sformatf("edge %0d", txn.serial))
    end
    latest = txn;
    account(txn, old);
    coverage_state.sample(txn, old, model.policy, model.decision);
  endfunction

  function automatic string shutdown_alarm();
    if (!model.empty() || latest.observed.settled.active != 0 ||
        latest.observed.settled.current != '0 || latest.observed.settled.successor != '0)
      return "NONEMPTY_SHUTDOWN";
    return "";
  endfunction

  function void finish(bit directed);
    string hole;
    if (shutdown_alarm() != "") `uvm_fatal("NONEMPTY_SHUTDOWN", "Ownership remained at shutdown")
    if (directed) begin
      for (int fault_id = 1; fault_id <= int'(DUPLICATE_SLOT_WRITE); fault_id++)
        if (!qualified.exists(fault_t'(fault_id)) || qualified[fault_t'(fault_id)] != 1)
          `uvm_fatal("DETECTOR", $sformatf("fault qualification count for %0d", fault_id))
      coverage_state.report_crosses();
      hole = coverage_state.missing();
      if (hole != "") `uvm_fatal("MANDATORY_BIN", hole)
      $display("MANDATORY_BINS_PASS profile=%0d rr_cursor_mask=%0d mode_event=21 visit_result=6 parallel_bins=%0d concurrency_stall_cross=%0d cursor_restart_cross=%0d retire_bind_emit_lanes=%0d placement_styles=2",
               profile, 64 * lanes, lanes + 1, lanes * lanes, 9 * lanes, lanes);
    end
    if (replay_in != 0) begin
      int tail_byte = $fgetc(replay_in);
      while (tail_byte inside {9, 10, 13, 32}) tail_byte = $fgetc(replay_in);
      if (tail_byte != -1) `uvm_fatal("REPLAY", "Extra baseline data")
      $fclose(replay_in);
      $display("REPLAY_PASS profile=%0d edges=%0d", profile, edge_count);
    end
    $fclose(trace_out);
    $display("SCHEDULER_COUNTS profile=%0d sampled=%0d run=%0d bound=%0d finals=%0d",
             profile, edge_count, run_edges, bind_count, final_count);
  endfunction
endclass
