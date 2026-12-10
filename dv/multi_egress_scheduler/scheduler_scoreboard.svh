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
  int unsigned publication_count;
  int unsigned dispatch_count;
  int unsigned epoch_publications;
  int unsigned epoch_dispatches;
  int unsigned epoch_finals;
  int profile;
  int lanes;
  int qualified[fault_t];
`ifdef SCHEDULER_PRODUCTION
  string required_observation_fault;
  int observed_faults;
  bit expect_rtl_failure;
  bit saw_rtl_trigger;
`endif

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
`ifdef SCHEDULER_PRODUCTION
    void'($value$plusargs("SCHED_OBSERVATION_FAULT=%s", required_observation_fault));
    expect_rtl_failure = $test$plusargs("SCHED_EXPECT_RTL_FAILURE");
`endif
    if (replay != "") begin
      replay_in = $fopen(replay, "r");
      if (replay_in == 0) `uvm_fatal("REPLAY", "Cannot open baseline")
    end
  endfunction

`ifdef SCHEDULER_PRODUCTION
  function automatic string rtl_alarm(fault_t fault);
    case (fault)
      WRONG_RR, POST_REFILL, STALE_STRICT: return "SELECT";
      EXTRA_QUANTUM, CLEAR_REPLACEMENT: return "DEFICIT";
      WRONG_QUEUE_DEBIT: return "QUEUE_BALANCE";
      WRONG_PORT_DEBIT, LOSE_CARRY: return "PORT_BALANCE";
      EARLY_BIND: return "BIND_WINDOW";
      RESET_RUN_CURSOR: return "CURSOR";
      DUPLICATE_SLOT_WRITE: return "SLOT_WRITE_COUNT";
      WRONG_SLOT_RTL: return "SLOT_WRITE_OWNER";
      REPEATED_PARK: return "NEW_PARK";
      LOST_CURRENT, SPURIOUS_CURRENT: return "CURRENT_VISIT";
      default: return "";
    endcase
  endfunction

  function automatic string observation_alarm(string fault);
    case (fault)
      "old-head-bypass", "shifted-edge": return "OLD_HEAD";
      "lost-lane": return "SELECT";
      "missing-slot-write": return "SLOT_CAPTURE";
      "duplicate-slot-write": return "SLOT_WRITE_COUNT";
      "wrong-slot-destination": return "SLOT_WRITE_OWNER";
      default: return "";
    endcase
  endfunction

  function automatic string compare_pins(sampled_t expected, trace_t txn, state_t old);
    bit reset_edge = txn.request.control == LOCAL_RESET;
    if (txn.old_heads !== (reset_edge ? '0 : old.head)) return "OLD_HEAD";
    if (txn.current_before !== (reset_edge ? '0 : old.retained)) return "CURRENT_VISIT";
    if (txn.new_park !== model.decision.parked) return "NEW_PARK";

    for (int lane = 0; lane < lanes; lane++) begin
      record_t wanted = expected.binding[lane];
      selection_t selection = wanted.present ? {1'b1, wanted.qid} : '0;
      bit allowed = !reset_edge && old.run && !old.successor[lane].present &&
                    old.current[lane].remaining <= 16;
      if (txn.window[lane] !== allowed) return "BIND_WINDOW";
      if (txn.selected[lane] !== selection) return "SELECT";
    end
    return "";
  endfunction

  function automatic string compare_slot_ops(sampled_t expected, trace_t txn);
    for (int lane = 0; lane < lanes; lane++) begin
      int write_count = 0;
      bit written_destination;
      for (int bank = 0; bank < 2; bank++) begin
        slot_op_t op = txn.slot_ops[lane][bank];
        bit retired_bank = expected.accepted[lane].final_beat &&
                           txn.active_bank_before[lane] == 1'(bank);
        if (op.clear !== retired_bank) return "SLOT_RETIRE";
        if (op.write) begin
          write_count++;
          written_destination = op.destination;
        end
      end
      if (write_count > 1) return "SLOT_WRITE_COUNT";
      if (write_count != int'(expected.binding[lane].present)) return "SLOT_CAPTURE";
      if (write_count == 1) begin
        bit expected_destination = txn.active_bank_after[lane];
        if (expected.settled.current[lane].record != expected.binding[lane])
          expected_destination = !expected_destination;
        if (expected_destination != written_destination) return "SLOT_WRITE_OWNER";
      end
      for (int bank = 0; bank < 2; bank++) begin
        slot_op_t op = txn.slot_ops[lane][bank];
        record_t settled = txn.banks_before[lane][bank];
        if (op.write) begin
          if (op.destination != 1'(bank)) return "SLOT_WRITE_OWNER";
          settled = txn.physical_writes[lane][bank];
        end else if (op.clear) settled = '0;
        if (txn.banks_after[lane][bank] !== settled) return "SLOT_PHYSICAL_STATE";
      end
    end
    return "";
  endfunction
`endif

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
`ifdef SCHEDULER_PRODUCTION
    if (actual.settled.retained !== expected.settled.retained) return "CURRENT_VISIT";
`endif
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
      epoch_publications = 0;
      epoch_dispatches = 0;
      epoch_finals = 0;
      foreach (bound_bytes[q]) begin
        bound_bytes[q] = 0;
        delivered_bytes[q] = 0;
        queue_debt[q] = 0;
      end
      foreach (port_debt[lane]) port_debt[lane] = 0;
    end
    if (txn.request.control == STOP &&
        (epoch_publications != epoch_dispatches || epoch_dispatches != epoch_finals))
      `uvm_fatal("EPOCH_COUNTS", "Publication, dispatch and final counts differ at idle STOP")
    if (!old.run || txn.request.control != HOLD) return;
    run_edges++;
    if (actual.appended.present) begin
      publication_count++;
      epoch_publications++;
    end
    foreach (pending[q]) pending[q] = 0;
    for (int lane = 0; lane < lanes; lane++) begin
      record_t binding = actual.binding[lane];
      record_t successor = actual.settled.successor[lane];
      slot_t current_slot = actual.settled.current[lane];
      longint unsigned bytes = binding.present ? longint'(binding.metadata.bytes) : 0;
      if (actual.popped[lane].present) begin
        dispatch_count++;
        epoch_dispatches++;
      end
      if (binding.present) begin
        bind_count++;
        bound_bytes[binding.qid] += bytes;
      end
      if (actual.accepted[lane].present) begin
        qid = int'(old.current[lane].record.qid);
        if (actual.accepted[lane].final_beat) begin
          final_count++;
          epoch_finals++;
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
`ifdef SCHEDULER_PRODUCTION
    alarm = compare_pins(expected, txn, old);
    if (alarm == "") alarm = compare_slot_ops(expected, txn);
    if (alarm == "")
`endif
      alarm = compare(expected, txn);
`ifdef SCHEDULER_PRODUCTION
    if (txn.fault != CLEAN && rtl_alarm(txn.fault) != "") begin
      saw_rtl_trigger = 1;
      if (expect_rtl_failure) begin
        if (alarm != rtl_alarm(txn.fault))
          `uvm_fatal("RTL_MUTATION", $sformatf("edge=%0d target=%s expected=%s got=%s",
                      txn.serial, txn.fault.name(), rtl_alarm(txn.fault), alarm))
        $display("RTL_MUTATION_DETECTED target=%s edge=%0d violation=%s",
                 txn.fault.name(), txn.serial, alarm);
        $fclose(trace_out);
        $display("SCHEDULER_MUTATION_PASS");
        $finish;
        return;
      end
    end
`else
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
`endif
    if (alarm != "") begin
`ifdef SCHEDULER_PRODUCTION
      $display("SCHED_PUBLIC edge=%0d check=%s control=%s publication=%h ready=%h offer=%h",
               txn.serial, alarm, txn.request.control.name(), txn.request.publication,
               txn.request.ready, txn.request.offer);
      $display("SCHED_PUBLIC expected_pop=%h observed_pop=%h expected_bind=%h observed_bind=%h",
               expected.popped, txn.observed.popped, expected.binding, txn.observed.binding);
      for (int lane = 0; lane < lanes; lane++) begin
        $display("SCHED_PUBLIC lane=%0d mode=%s cursor_before=%0d expected_cursor=%0d observed_cursor=%0d bind_window=%0d",
                 lane, model.policy.mode[lane].name(), old.cursor[lane], expected.settled.cursor[lane],
                 txn.observed.settled.cursor[lane], txn.window[lane]);
        if (expected.settled.port_balance[lane] != txn.observed.settled.port_balance[lane])
          $display("SCHED_PUBLIC lane=%0d expected_port_q16=%0d observed_port_q16=%0d",
                   lane, expected.settled.port_balance[lane], txn.observed.settled.port_balance[lane]);
        for (int cls = 0; cls < CLASSES; cls++) begin
          int qid = lane * CLASSES + cls;
          if (txn.old_heads[qid].present)
            $display("SCHED_PUBLIC qid=%0d head_bytes=%0d queue_balance_q16=%0d",
                     qid, txn.old_heads[qid].metadata.bytes, old.queue_balance[qid]);
          if (expected.settled.queue_balance[qid] != txn.observed.settled.queue_balance[qid])
            $display("SCHED_PUBLIC qid=%0d expected_queue_q16=%0d observed_queue_q16=%0d",
                     qid, expected.settled.queue_balance[qid], txn.observed.settled.queue_balance[qid]);
        end
      end
      $display("SCHED_PUBLIC current_before=%h expected_current=%h observed_current=%h expected_new_park=%h observed_new_park=%h",
               txn.current_before, expected.settled.retained, txn.observed.settled.retained,
               model.decision.parked, txn.new_park);
      $display("SCHED_PUBLIC expected_accept=%h observed_accept=%h expected_capture=%h observed_capture=%h slot_controls=%h",
               expected.accepted, txn.observed.accepted, expected.slot_write,
               txn.physical_writes, txn.slot_ops);
`endif
      $display("EDGE_MISMATCH edge=%0d expected=%h observed=%h", txn.serial, expected, txn.observed);
      `uvm_fatal(alarm, $sformatf("edge %0d", txn.serial))
    end
`ifdef SCHEDULER_PRODUCTION
    if (item.observation_fault != "") begin
      string wanted = observation_alarm(required_observation_fault);
      alarm = compare_pins(expected, item.altered, old);
      if (alarm == "") alarm = compare_slot_ops(expected, item.altered);
      if (wanted == "" || item.observation_fault != required_observation_fault || alarm != wanted)
        `uvm_fatal("OBSERVATION_DETECTOR",
                   $sformatf("fault=%s edge=%0d expected=%s got=%s",
                             item.observation_fault, txn.serial, wanted, alarm))
      observed_faults++;
      $display("OBSERVATION_DETECTOR_PASS fault=%s edge=%0d alarm=%s",
               item.observation_fault, txn.serial, alarm);
    end
`endif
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
    if (edge_count == 0 || run_edges == 0 || bind_count == 0 || dispatch_count != bind_count)
      `uvm_fatal("COUNTS", "No meaningful checked work or dispatch/bind count mismatch")
`ifdef SCHEDULER_PRODUCTION
    if (expect_rtl_failure)
      `uvm_fatal("RTL_MUTATION", "Mutated run ended without its named live detector")
    if ($test$plusargs("SCHED_RTL_WITNESS") && !$test$plusargs("SCHED_RTL_NEIGHBOR") &&
        !saw_rtl_trigger)
      `uvm_fatal("RTL_WITNESS", "The unmodified candidate never reached the mutation trigger")
    if (required_observation_fault != "" && observed_faults != 1)
      `uvm_fatal("OBSERVATION_DETECTOR", "Expected one live negative at its trigger")
`endif
    if (directed) begin
`ifndef SCHEDULER_PRODUCTION
      for (int fault_id = 1; fault_id <= int'(DUPLICATE_SLOT_WRITE); fault_id++)
        if (!qualified.exists(fault_t'(fault_id)) || qualified[fault_t'(fault_id)] != 1)
          `uvm_fatal("DETECTOR", $sformatf("fault qualification count for %0d", fault_id))
`endif
      coverage_state.report_crosses();
      hole = coverage_state.missing();
      if (hole != "") `uvm_fatal("MANDATORY_BIN", hole)
      $display("MANDATORY_BINS_PASS profile=%0d rr_cursor_mask=%0d mode_event=21 visit_result=6 parallel_bins=%0d concurrency_stall_cross=%0d cursor_restart_cross=%0d retire_bind_emit_lanes=%0d placement_styles=%0d",
               profile, 64 * lanes, lanes + 1, lanes * lanes, 9 * lanes, lanes,
               $countones(coverage_state.handoff_styles));
    end
    if (replay_in != 0) begin
      int tail_byte = $fgetc(replay_in);
      while (tail_byte inside {9, 10, 13, 32}) tail_byte = $fgetc(replay_in);
      if (tail_byte != -1) `uvm_fatal("REPLAY", "Extra baseline data")
      $fclose(replay_in);
      $display("REPLAY_PASS profile=%0d edges=%0d", profile, edge_count);
    end
    $fclose(trace_out);
    $display("SCHEDULER_COUNTS profile=%0d sampled=%0d run=%0d publications=%0d dispatches=%0d bound=%0d finals=%0d",
             profile, edge_count, run_edges, publication_count, dispatch_count, bind_count, final_count);
  endfunction
endclass
