// Functional bins are populated from checked observations. Array indices are
// physical lanes and published encodings; the instance supplies the profile.
class scheduler_coverage;
  bit rr_masks[LANES][4][16];
  bit mode_events[3][7];
  bit queue_updates[3][2][7];
  bit pop_updates[3][2];
  bit priority_win[4];
  bit lower_when_blocked;
  bit visit_results[7];
  bit stalled_cross[LANES+1][LANES];
  bit parallel_count[LANES+1];
  bit lane_hole;
  bit slots[3][3][4];
  bit limit_cross[4][4][3];
  bit reset_bins[4];
  bit cursor_restart[3][3][LANES];
  mode_t stop_mode[LANES];
  bit [LANES-1:0][1:0] stopped_cursor;
  record_t handoff_owner[LANES];
  bit handoff_rotated[LANES];
  bit [LANES-1:0] handoff_emit;
  bit [1:0] handoff_styles;
  bit different_queue_append;
  bit multiple_parked;
  bit carried_at_max;
  bit refill_full;
  bit quantum_min;
  bit quantum_max;
  bit credit_bound;
`ifdef SCHEDULER_PRODUCTION
  typedef enum int {NO_PEER, RETAIN_PEER, DRAIN_PEER, MISS_PEER} park_peer_t;
  bit [3:0] park_peers;
  bit [LANES-1:0] current_from_resume;
  bit reparking;
  bit parked_cursor_hold;
`endif
  int profile;
  int lanes;
  int previous_high[LANES];
  int previous_low_bind[LANES];

  function new(int profile);
    this.profile = profile;
    lanes = egress_count(profile);
    foreach (previous_high[lane]) begin
      previous_high[lane] = -10;
      previous_low_bind[lane] = -10;
    end
  endfunction

  function automatic void observe_limits(state_t old, config_t policy, int lane);
    for (int c = 0; c < CLASSES; c++) begin
      int qid = CLASSES * lane + c;
      record_t head = old.head[qid];
      int enabled = int'(policy.queue_bucket[qid].enabled) +
                    2 * int'(policy.port_bucket[lane].enabled);
      logic [31:0] cost = {head.metadata.bytes, 16'b0};
      int side = 0;
      int relation_code = 2;
      if (!head.present) continue;
      if (enabled[0] && old.queue_balance[qid] < cost) side |= 1;
      if (enabled[1] && old.port_balance[lane] < cost) side |= 2;
      if (side != 0) relation_code = 0;
      else if ((enabled[0] && old.queue_balance[qid] == cost) ||
               (enabled[1] && old.port_balance[lane] == cost)) relation_code = 1;
      limit_cross[enabled][side][relation_code] = 1;
    end
  endfunction

  function automatic void observe_reset(state_t old);
    reset_bins[2] |= old.active != 0;
    for (int lane = 0; lane < lanes; lane++) begin
      reset_bins[3] |= old.successor[lane].present;
      previous_high[lane] = -10;
      previous_low_bind[lane] = -10;
      for (int c = 0; c < CLASSES; c++) begin
        int qid = lane * CLASSES + c;
        reset_bins[0] |= old.visit_open[qid] && !(old.retained[lane] && old.cursor[lane] == 2'(c));
        reset_bins[1] |= old.head[qid].present &&
                          (old.queue_balance[qid] == {old.head[qid].metadata.bytes, 16'b0} ||
                           old.port_balance[lane] == {old.head[qid].metadata.bytes, 16'b0});
      end
    end
  endfunction

`ifdef SCHEDULER_PRODUCTION
  function automatic void observe_park(trace_t txn, state_t old, decisions_t decisions, int lane);
    bit bound = txn.observed.binding[lane].present;
    bit keep_current = txn.observed.settled.retained[lane];
    visit_t visit_result = decisions.visit[lane];
    int cursor_qid = lane * CLASSES + int'(old.cursor[lane]);

    if (txn.new_park[lane]) begin
      if (bound) park_peers[keep_current ? RETAIN_PEER : DRAIN_PEER] = 1;
      else park_peers[visit_result == NO_VISIT ? NO_PEER : MISS_PEER] = 1;
      reparking |= current_from_resume[lane];
    end
    if (txn.window[lane] && !txn.new_park[lane] && !bound &&
        !old.retained[lane] && old.visit_open[cursor_qid] &&
        decisions.eligible[lane] == 0 &&
        txn.observed.settled.cursor[lane] == old.cursor[lane])
      parked_cursor_hold = 1;

    current_from_resume[lane] = keep_current &&
        (visit_result == RESUME_BIND ||
         (current_from_resume[lane] && !txn.new_park[lane] &&
          txn.observed.settled.cursor[lane] == old.cursor[lane]));
  endfunction
`endif

  function automatic void observe_lane(trace_t txn, state_t old, config_t policy,
                                       decisions_t decisions, int lane);
    sampled_t actual = txn.observed;
    record_t binding = actual.binding[lane];
    int mode = int'(policy.mode[lane]);
    int high = int'(policy.high_class[lane]);
    int occupancy = int'(old.current[lane].record.present) + int'(old.successor[lane].present);
    int remaining = int'(old.current[lane].remaining);
    int arrival = 3;
    int qid;
    int depth;
    bit same_q;
    visit_t result = decisions.visit[lane];

    mode_events[mode][0] |= !binding.present && !actual.appended.present;
    mode_events[mode][1] |= actual.appended.present && int'(actual.appended.qid) / CLASSES == lane;
    mode_events[mode][2] |= binding.present;
    mode_events[mode][3] |= actual.accepted[lane].present;
    mode_events[mode][4] |= actual.promoted[lane].present;
    mode_events[mode][5] |= txn.request.offer[lane] && !txn.request.ready[lane];
    mode_events[mode][6] |= occupancy == 2;
    if (mode == int'(RR) && decisions.opportunity[lane])
      rr_masks[lane][old.cursor[lane]][decisions.eligible[lane]] = 1;

    if (actual.appended.present && old.depth[actual.appended.qid] == 0)
      queue_updates[0][1][NO_VISIT] = 1;
    if (binding.present) begin
      qid = int'(binding.qid);
      depth = old.depth[qid] == 1 ? 1 : 2;
      same_q = actual.appended.present && actual.appended.qid == binding.qid;
      pop_updates[depth][same_q] = 1;
      queue_updates[depth][same_q][result] = 1;
      different_queue_append |= actual.appended.present && !same_q;
    end
    if (result != NO_VISIT) begin
      visit_results[result] = 1;
      quantum_min |= policy.quantum[decisions.visited_qid[lane]] == 64;
      quantum_max |= policy.quantum[decisions.visited_qid[lane]] == 4096;
      credit_bound |= int'(decisions.visit_credit[lane]) == 4096 + frame_max(profile) - 1;
    end

    if (mode == int'(STRICT_DRR)) begin
      if (binding.present && int'(binding.qid) % CLASSES == high) begin
        if ($countones(decisions.eligible[lane]) > 1) priority_win[high] = 1;
      end else if (binding.present && old.head[lane * CLASSES + high].present &&
                   !decisions.eligible[lane][high]) lower_when_blocked = 1;
      if (actual.appended.present && int'(actual.appended.qid) == lane * CLASSES + high) begin
        previous_high[lane] = int'(txn.serial);
        if (remaining == 17 && actual.accepted[lane].present) arrival = 0;
        else if (remaining == 16 && occupancy == 1) arrival = 1;
        else if (previous_low_bind[lane] == int'(txn.serial) - 1) arrival = 2;
      end else if (remaining == 16 && occupancy == 1 &&
                   previous_high[lane] == int'(txn.serial) - 1) arrival = 0;
      if (remaining inside {[15:17]}) slots[17 - remaining][occupancy][arrival] = 1;
      if (binding.present && int'(binding.qid) % CLASSES != high)
        previous_low_bind[lane] = int'(txn.serial);
    end
    observe_limits(old, policy, lane);
  endfunction

  function automatic void observe_control(trace_t txn, config_t policy);
    case (txn.request.control)
      LOCAL_RESET: stopped_cursor = '0;
      STOP: begin
        stopped_cursor = txn.observed.settled.cursor;
        for (int lane = 0; lane < lanes; lane++) stop_mode[lane] = policy.mode[lane];
      end
      START: begin
        for (int lane = 0; lane < lanes; lane++)
          if (stopped_cursor[lane] != 0 && txn.observed.settled.cursor[lane] == stopped_cursor[lane])
            cursor_restart[stop_mode[lane]][policy.mode[lane]][lane] = 1;
        stopped_cursor = '0;
      end
      default: ;
    endcase
  endfunction

  function automatic void observe_handoff(trace_t txn, state_t old, int lane);
    sampled_t actual = txn.observed;
    record_t captured = actual.slot_write[lane];
    if (handoff_owner[lane].present && actual.accepted[lane].present &&
        actual.accepted[lane].descriptor == handoff_owner[lane].descriptor) begin
      handoff_emit[lane] = 1;
      handoff_styles[handoff_rotated[lane]] = 1;
    end
    handoff_owner[lane] = '0;
    if (actual.accepted[lane].final_beat && !old.successor[lane].present &&
        captured.present && captured == actual.promoted[lane] &&
        captured == actual.settled.current[lane].record && !actual.settled.successor[lane].present) begin
      handoff_owner[lane] = captured;
      handoff_rotated[lane] = txn.active_bank_before[lane] != txn.active_bank_after[lane];
    end
  endfunction

  function automatic void sample(trace_t txn, state_t old, config_t policy,
                                 decisions_t decisions);
    int count = 0;
    bit [LANES-1:0] binds = 0;
    int parked;
    observe_control(txn, policy);
    if (txn.request.control == LOCAL_RESET) observe_reset(old);
    if (txn.request.control != HOLD || !old.run) begin
`ifdef SCHEDULER_PRODUCTION
      current_from_resume = '0;
`endif
      foreach (handoff_owner[lane]) handoff_owner[lane] = '0;
      return;
    end

    for (int lane = 0; lane < lanes; lane++) begin
      binds[lane] = txn.observed.binding[lane].present;
      observe_lane(txn, old, policy, decisions, lane);
      observe_handoff(txn, old, lane);
`ifdef SCHEDULER_PRODUCTION
      observe_park(txn, old, decisions, lane);
`endif
    end
    count = $countones(binds);
    parallel_count[count] = 1;
    lane_hole |= (binds >> 1) != 0 && !binds[0];
    for (int lane = 0; lane < lanes; lane++) begin
      parked = 0;
      for (int c = 0; c < CLASSES; c++) begin
        if (txn.observed.settled.visit_open[lane * CLASSES + c] &&
            !(txn.observed.settled.retained[lane] && txn.observed.settled.cursor[lane] == 2'(c)))
          parked++;
      end
      multiple_parked |= parked > 1;
      if (!binds[lane] && old.successor[lane].present &&
          txn.request.offer[lane] && !txn.request.ready[lane]) stalled_cross[count][lane] = 1;
      if (old.successor[lane].present &&
          txn.observed.settled.port_balance[lane] > old.port_balance[lane]) refill_full = 1;
      if (policy.port_bucket[lane].enabled && !binds[lane] &&
          ({1'b0, old.port_balance[lane]} + {13'b0, policy.port_bucket[lane].rate}
           >= 33'h1_0000_0000))
        carried_at_max |= txn.observed.settled.port_balance[lane] == 32'hffff0000;
    end
  endfunction

  function automatic void report_crosses();
`ifdef SCHEDULER_PRODUCTION
    for (int result = int'(NO_PEER); result <= int'(MISS_PEER); result++) begin
      park_peer_t peer = park_peer_t'(result);
      if (park_peers[peer]) $display("BIN profile=%0d new_park_peer=%s", profile, peer.name());
    end
    $display("BIN profile=%0d parked_cursor_hold=%0b resume_then_repark=%0b",
             profile, parked_cursor_hold, reparking);
`endif
    foreach (cursor_restart[old_mode, new_mode, lane])
      if (cursor_restart[old_mode][new_mode][lane])
        $display("BIN profile=%0d stop_mode=%0d restart_mode=%0d cursor_lane=%0d",
                 profile, old_mode, new_mode, lane);
    for (int lane = 0; lane < lanes; lane++)
      if (handoff_emit[lane]) $display("BIN profile=%0d retire_bind_next_edge_lane=%0d", profile, lane);
    foreach (mode_events[mode, event_id])
      if (mode_events[mode][event_id])
        $display("BIN profile=%0d mode=%0d event=%0d", profile, mode, event_id);
    foreach (queue_updates[depth, same_q, result])
      if (queue_updates[depth][same_q][result])
        $display("BIN profile=%0d depth=%0d same_q_append=%0d visit=%0d", profile, depth, same_q, result);
    foreach (slots[remainder, occupied, arrival])
      if (slots[remainder][occupied][arrival])
        $display("BIN profile=%0d remainder=%0d slots=%0d arrival_code=%0d",
                 profile, 17 - remainder, occupied, arrival);
    foreach (limit_cross[enabled, limiting, relation_code])
      if (limit_cross[enabled][limiting][relation_code])
        $display("BIN profile=%0d enabled=%0d limiting=%0d relation=%0d",
                 profile, enabled, limiting, relation_code);
    foreach (stalled_cross[binds, lane])
      if (stalled_cross[binds][lane])
        $display("BIN profile=%0d concurrent_binds=%0d stalled_full_lane=%0d", profile, binds, lane);
  endfunction

  function automatic string missing();
    for (int lane = 0; lane < lanes; lane++) begin
      if (!handoff_emit[lane]) return $sformatf("retire, bind and next-edge emit lane %0d", lane);
      for (int old_mode = 0; old_mode < 3; old_mode++)
        for (int new_mode = 0; new_mode < 3; new_mode++)
          if (!cursor_restart[old_mode][new_mode][lane])
            return $sformatf("cursor restart %0d to %0d lane %0d", old_mode, new_mode, lane);
      for (int cursor = 0; cursor < 4; cursor++)
        for (int mask = 0; mask < 16; mask++)
          if (!rr_masks[lane][cursor][mask])
            return $sformatf("RR mask lane=%0d cursor=%0d mask=%0h", lane, cursor, mask);
      for (int count = 0; count < lanes; count++)
        if (!stalled_cross[count][lane])
          return $sformatf("concurrency %0d with full stalled lane %0d", count, lane);
    end
    for (int count = 0; count <= lanes; count++)
      if (!parallel_count[count]) return $sformatf("parallel count %0d", count);
    if (!lane_hole) return "lane hole";
`ifdef SCHEDULER_PRODUCTION
    if (!handoff_styles[0]) return "same-edge direct replacement";
    for (int result = int'(NO_PEER); result <= int'(MISS_PEER); result++) begin
      park_peer_t peer = park_peer_t'(result);
      if (!park_peers[peer]) return $sformatf("new park with %s", peer.name());
    end
    if (!parked_cursor_hold || !reparking) return "parked cursor hold and resume then re-park";
`else
    if (handoff_styles != 2'b11) return "same-edge capture placement styles";
`endif
    foreach (mode_events[mode, event_id])
      if (!mode_events[mode][event_id])
        return $sformatf("mode %0d event %0d", mode, event_id);
    for (int result = 1; result <= int'(RESUME_MISS); result++)
      if (!visit_results[result]) return $sformatf("visit result %0d", result);
    for (int depth = 1; depth <= 2; depth++)
      for (int same_q = 0; same_q <= 1; same_q++)
        if (!pop_updates[depth][same_q])
          return $sformatf("pop depth %0d append %0d", depth, same_q);
    if (!queue_updates[0][1][NO_VISIT] || !queue_updates[1][1][NEW_BIND] ||
        !queue_updates[1][0][NEW_BIND] || !queue_updates[2][0][KEEP_BIND] ||
        !queue_updates[1][1][KEEP_BIND] || !different_queue_append)
      return "queue update and visit cross";
    foreach (priority_win[high]) if (!priority_win[high])
      return $sformatf("strict class %0d wins", high);
    if (!lower_when_blocked || !multiple_parked) return "priority cap or multiple parked";
    if (!slots[0][1][0] || !slots[1][1][0] || !slots[1][1][1] || !slots[2][2][2] ||
        !slots[2][1][3] || !slots[1][2][3] || !slots[2][2][3]) return "strict arrival and slot boundary";
    if (!limit_cross[0][0][2] || !limit_cross[1][1][0] ||
        !limit_cross[2][2][0] || !limit_cross[3][1][0] || !limit_cross[3][2][0] ||
        !limit_cross[3][3][0]) return "token limiting-side cross";
    for (int enabled = 1; enabled <= 3; enabled++)
      if (!limit_cross[enabled][0][1] || !limit_cross[enabled][0][2])
        return $sformatf("token balance relations enabled %0d", enabled);
    foreach (reset_bins[index]) if (!reset_bins[index]) return $sformatf("reset bin %0d", index);
    if (!carried_at_max || !refill_full) return "carry or refill while full";
    if (!quantum_min || !quantum_max || !credit_bound) return "quantum limits or exact deficit bound";
    return "";
  endfunction
endclass
