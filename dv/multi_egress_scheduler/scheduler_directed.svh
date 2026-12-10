class scheduler_directed extends scheduler_sequence;
  function new(string name = "scheduler_directed");
    super.new(name);
  endfunction

  `include "scheduler_ruling_witnesses.svh"

  function automatic bit opportunity(int lane = 0);
    state_t observed = state();
    return !observed.successor[lane].present && observed.current[lane].remaining <= 16;
  endfunction

  task automatic await_opportunity(int lane = 0);
    for (int beat = 0; beat <= 2 * ((max_bytes + 7) / 8); beat++) begin
      if (opportunity(lane)) return;
      cycle(LANES'(1 << lane));
    end
    require(0, "TX caller did not expose a binding opportunity");
  endtask

  task automatic rr_point(int lane, int cursor, int mask, fault_t fault = CLEAN);
    int base_qid = CLASSES * lane;
    int previous_class = (cursor + 3) % CLASSES;
    int expected_class = -1;
    bit [LANES-1:0] ready = LANES'(1 << lane);
    record_t original;
    boot(policy_for(RR));
    publish(base_qid + previous_class, 60);
    publish(base_qid + previous_class, 65, 0, 1);
    cycle();
    require(state().cursor[lane] == 2'(cursor), "RR cursor witness setup");
    require(state().successor[lane].present, "RR mask gathered with no slot open");
    for (int c = 0; c < CLASSES; c++)
      if (mask[c]) publish(base_qid + c, 60 + c * 5, 0, c[0]);
    repeat (8) cycle(ready);
    for (int offset = 0; offset < CLASSES; offset++) begin
      int c = (cursor + offset) % CLASSES;
      if (mask[c]) begin
        expected_class = c;
        break;
      end
    end
    original = expected_class < 0 ? '0 : state().head[base_qid + expected_class];
    cycle(0, '0, fault);
    require(binding(lane) == original, "RR exact rotated eligible class and FIFO head");
    if (expected_class >= 0) begin
      require(state().cursor[lane] == 2'(expected_class + 1), "RR advance past selected class");
      for (int offset = 0; offset < CLASSES; offset++) begin
        int c = (cursor + offset) % CLASSES;
        if (mask[c] && c != expected_class) begin
          await_opportunity(lane);
          original = state().head[base_qid + c];
          cycle(ready);
          require(binding(lane).present && binding(lane) == original,
                  "exact RR dequeue order across the remaining classes");
        end
      end
    end
  endtask

  task automatic rr_sweep();
    for (int lane = 0; lane < lanes; lane++)
      for (int cursor = 0; cursor < CLASSES; cursor++)
        for (int mask = 0; mask < (1 << CLASSES); mask++) rr_point(lane, cursor, mask);
`ifndef SCHEDULER_PRODUCTION
    rr_point(0, 3, 3, WRONG_RR);
`endif
  endtask

  task automatic parallel_edge(int count, int stalled = -1);
    bit [LANES-1:0] selected = LANES'((1 << count) - 1);
    bit [LANES-1:0] expected;
    bit [LANES-1:0] observed = 0;
    record_t candidates[LANES];
    int peer = (stalled + 1) % lanes;
    boot(policy_for(RR));
    for (int lane = 0; lane < lanes; lane++) publish(CLASSES * lane, 136, 0, lane[0]);
    cycle();
    for (int lane = 0; lane < lanes; lane++) begin
      candidates[lane] = publication(CLASSES * lane + 1, lane == 0 ? max_bytes : 60 + 5 * lane,
                                     !lane[0]);
      require(candidates[lane].present, "parallel candidate ownership");
      cycle(0, candidates[lane]);
    end
    expected = count == 1 ? selected << 1 : selected;
    cycle(expected);
    cycle();
    for (int lane = 0; lane < lanes; lane++) begin
      observed[lane] = binding(lane).present;
      if (expected[lane]) require(binding(lane) == candidates[lane], "parallel complete old records");
    end
    require(observed == expected, "parallel binding mask, including physical holes");
    if (stalled < 0) return;
    publish(peer * CLASSES + 2, 65);
    repeat (16) cycle(LANES'(1 << peer));
    await_opportunity(peer);
    cycle();
    require(binding(peer).present && binding(peer).qid == 4'(peer * CLASSES + 2) &&
            state().successor[stalled].present, "stalled full lane must leave peer opportunity usable");
  endtask

  task automatic stalled_cross(int stalled, int count);
    bit [LANES-1:0] open_peers = 0;
    bit [LANES-1:0] bound = 0;
    int selected = 0;
    boot(policy_for(RR));
    for (int lane = 0; lane < lanes; lane++) publish(CLASSES * lane, 136);
    cycle();
    for (int lane = 0; lane < lanes; lane++) publish(CLASSES * lane + 1, 60);
    cycle(LANES'(1 << stalled));
    cycle();
    require(binding(stalled).present && state().successor[stalled].present,
            "stalled lane fills before advancing peer lanes");
    for (int lane = 0; lane < lanes; lane++) begin
      if (lane != stalled && selected < count) begin
        open_peers[lane] = 1;
        selected++;
      end
    end
    cycle(open_peers);
    cycle();
    for (int lane = 0; lane < lanes; lane++) bound[lane] = binding(lane).present;
    require(bound == open_peers && state().successor[stalled].present,
            "cross of peer concurrency and full stalled lane");
    drain();
  endtask

  task automatic descriptor_order(int depth, bit replace_head, fault_t fault = CLEAN);
    record_t old_head;
    record_t old_second;
    record_t new_record;
    boot(policy_for(RR));
    publish(3, 136);
    cycle();
    old_head = publication(0, 65, 1);
    cycle(0, old_head);
    if (depth > 1) begin
      old_second = publication(0, 60);
      cycle(0, old_second);
    end
    cycle(1);
    new_record = publication(replace_head ? 0 : 1, 129);
    cycle(0, new_record, fault);
    require(binding() == old_head && checks.latest.observed.slot_write[0] == old_head,
            "old complete record at pop and slot capture");
    require(state().head[0] == (depth > 1 ? old_second : replace_head ? new_record : '0),
            "merged queue head after FIFO pop");
    require(int'(state().depth[0]) == depth - 1 + int'(replace_head), "merged queue depth");
    drain();
  endtask

  task automatic drr_threshold();
    config_t policy = policy_for(DRR);
    policy.quantum[0] = 64;
    boot(policy);
    publish(0, 65);
    publish(0, 64);
    require(!binding().present && state().deficit[0] == 64, "first 65-byte visit must miss at 64");
    cycle();
    require(binding().metadata.bytes == 65 && state().deficit[0] == 63 && state().visit_open[0],
            "second new visit has 128, debits 65 and retains 63");
    cycle();
    require(!binding().present && state().deficit[0] == 63 && !state().visit_open[0],
            "retained visit fails with 63 against a 64-byte head");
    cycle();
    require(binding().metadata.bytes == 64 && state().deficit[0] == 0 && !state().active[0],
            "empty queue clears deficit on the later visit");
    drain();

    boot(policy);
    publish(0, 64);
    publish(0, 65);
    require(binding().metadata.bytes == 64 && state().visit_open[0] && state().deficit[0] == 0,
            "exact 64-byte fit leaves an open zero-credit visit");
    drain();
    boot(policy);
    publish(0, 64);
    cycle();
    require(binding().metadata.bytes == 64 && !state().active[0], "single old head empties");
    publish(0, 64);
    require(!binding().present && state().active[0], "next-edge republish after true emptiness is deferred");
    cycle();
    require(binding().metadata.bytes == 64 && !state().active[0] && state().deficit[0] == 0,
            "same class opens a fresh visit after true emptiness");
    drain();
  endtask

  task automatic drr_replace(fault_t fault = CLEAN);
    config_t policy = policy_for(DRR);
    policy.quantum[0] = 128;
    boot(policy);
    publish(0, 65, 0, 1);
    publish(0, 60, 0, 0, fault);
    require(binding().metadata.bytes == 65 && state().deficit[0] == 63 &&
            state().visit_open[0] && state().head[0].metadata.bytes == 60,
            "new DRR visit retains merged nonempty replacement");
    publish(0, 60);
    require(binding().metadata.bytes == 60 && state().deficit[0] == 3 &&
            state().visit_open[0] && state().depth[0] == 1,
            "retained visit accounts for singleton replacement");
    drain();
  endtask

  task automatic drr_bound();
    config_t policy = policy_for(DRR);
    int lengths[$];
    int length;
    policy.quantum[0] = 4096;
    if (profile == 0) begin
      lengths.push_back(1280);
      lengths.push_back(1281);
    end else begin
      repeat (20) lengths.push_back(192);
      lengths.push_back(65);
    end
    boot(policy);
    length = lengths.pop_front();
    publish(0, length);
    while (lengths.size() != 0) begin
      await_opportunity();
      length = lengths.pop_front();
      publish(0, length, 1);
      require(binding().present && state().visit_open[0], "continuous backlog holds DRR visit");
    end
    await_opportunity();
    publish(0, max_bytes, 1);
    require(binding().present && int'(state().deficit[0]) == max_bytes - 1,
            "hand-computed residual before maximum frame");
    await_opportunity();
    cycle(1);
    require(!binding().present && !state().visit_open[0] &&
            int'(state().deficit[0]) == max_bytes - 1, "maximum frame fails by one byte");
    cycle(1);
    require(int'(binding().metadata.bytes) == max_bytes && state().deficit[0] == 0,
            "new quantum reaches published transient bound before dispatch");
    drain();
  endtask

  task automatic park(bit fits_on_resume, bit multiple = 0, fault_t fault = CLEAN);
    config_t policy = policy_for(DRR);
    int q0_saved = fits_on_resume ? 4096 - max_bytes : 4;
    policy.quantum[0] = 13'(max_bytes + q0_saved);
    policy.queue_bucket[0] = bucket();
    if (multiple) begin
      policy.quantum[1] = 4096;
      policy.queue_bucket[1] = bucket();
    end
    boot(policy);
    publish(0, max_bytes);
    publish(0, max_bytes, 0, 1);
    publish(1, multiple ? max_bytes : 60);
    publish(0, 60);
    await_opportunity();
    if (multiple) publish(1, max_bytes, 1);
    else cycle(1);
    require(binding().qid == 1 && binding().present && state().visit_open[0] &&
            int'(state().deficit[0]) == q0_saved, "park without second quantum, fitting peer binds");
    if (multiple) begin
      publish(2, 60);
      await_opportunity();
      cycle(1);
      require(binding().present && binding().qid == 2 && state().visit_open[1:0] == 2'b11,
              "two saved visits survive a third class binding");
      for (int edge_id = 0; edge_id < max_bytes; edge_id++) begin
        if (state().queue_balance[0] == (32'(max_bytes) << 16) &&
            state().queue_balance[1] == (32'(max_bytes) << 16)) break;
        cycle();
      end
      require(state().queue_balance[0] == (32'(max_bytes) << 16) &&
              state().queue_balance[1] == (32'(max_bytes) << 16),
              "both parked classes refill while the second slot is occupied");
      await_opportunity();
      cycle(1);
      require(binding().present && binding().qid == 0 && state().visit_open[1],
              "parked classes resume in cursor order with peer credit retained");
      boot(policy_for(RR));
      return;
    end
    for (int edge_id = 0; edge_id < max_bytes; edge_id++) begin
      if (state().queue_balance[0] == (32'(max_bytes) << 16)) break;
      cycle(1);
      require(!binding().present, "parked head cannot bind while tokens are low");
    end
    require(opportunity() && state().queue_balance[0] == (32'(max_bytes) << 16),
            "parked head reaches exact threshold on an open edge");
    cycle(1, '0, fault);
    if (fits_on_resume)
      require(binding().present && int'(binding().metadata.bytes) == max_bytes &&
              int'(state().deficit[0]) == q0_saved - max_bytes,
              "resumed visit binds with saved credit only");
    else
      require(!binding().present && state().deficit[0] == 4 && !state().visit_open[0] &&
              state().cursor[0] == 1, "resumed visit fails and advances without quantum");
    drain();
  endtask

  task automatic strict_with_parked_peer();
    config_t policy = policy_for(STRICT_DRR);
    state_t saved;
    policy.high_class[0] = 3;
    policy.quantum[0] = 4096;
    policy.queue_bucket[0] = bucket();
    boot(policy);
    publish(0, max_bytes);
    publish(0, max_bytes, 0, 1);
    publish(1, 60);
    await_opportunity();
    cycle(1);
    require(binding().present && binding().qid == 1 && state().visit_open[0] &&
            state().deficit[0] != 0 && !state().retained[0], "lower visit is parked with saved credit");
    publish(3, 60, 0, 1);
    await_opportunity();
    saved = state();
    cycle(1);
    require(binding().present && binding().qid == 3 && state().deficit == saved.deficit &&
            state().visit_open == saved.visit_open && state().retained == saved.retained &&
            state().cursor == saved.cursor, "strict service preserves nonzero parked peer state");
    drain();
  endtask

  task automatic park_without_peer();
    config_t policy = policy_for(DRR);
    policy.quantum[0] = 4096;
    policy.queue_bucket[0] = bucket();
    boot(policy);
    publish(0, max_bytes);
    publish(0, max_bytes, 0, 1);
    await_opportunity();
    require(state().retained[0] && state().cursor[0] == 0 &&
            state().queue_balance[0] < (32'(max_bytes) << 16),
            "current visit reaches the first blocked opportunity with no peer");
    cycle(1);
    require(!binding().present && !state().retained[0] && state().visit_open[0] &&
            state().cursor[0] == 1, "first blocked visit parks without a dispatch");
    cycle(1);
    require(!binding().present && state().cursor[0] == 1,
            "an already parked visit leaves the cursor alone");
    drain();
  endtask

  task automatic park_with_peer(bit retains);
    config_t policy = policy_for(DRR);
    int saved = 4096 - max_bytes;
    policy.quantum[0] = 4096;
    policy.queue_bucket[0] = bucket();
    policy.quantum[1] = retains ? 128 : 64;
    boot(policy);
    publish(0, max_bytes);
    publish(0, max_bytes, 0, 1);
    publish(1, retains ? 60 : 65);
    if (retains) publish(1, 60, 0, 1);
    await_opportunity();
    cycle(1);
    require(checks.latest.new_park[0] && state().visit_open[0] &&
            int'(state().deficit[0]) == saved, "park preserves credit on the peer's attempt edge");
    if (retains)
      require(binding().present && binding().qid == 1 && state().retained[0] &&
              state().cursor[0] == 1 && state().deficit[1] == 68,
              "peer debit keeps the peer current on the park edge");
    else
      require(!binding().present && !state().retained[0] && state().cursor[0] == 2 &&
              state().deficit[1] == 64 && !state().visit_open[1],
              "peer credit miss closes the peer and advances its cursor");
    drain();
  endtask

  task automatic resume_and_repark();
    config_t policy = policy_for(DRR);
    policy.quantum[0] = 4096;
    policy.queue_bucket[0] = bucket();
    boot(policy);
    publish(0, max_bytes);
    publish(0, max_bytes, 0, 1);
    await_opportunity();
    cycle(1);
    require(checks.latest.new_park[0] && !state().retained[0],
            "initial blocked opportunity parks the current visit");
    while (state().queue_balance[0] < (32'(max_bytes) << 16)) cycle(1);
    publish(0, max_bytes, 1);
    require(binding().present && binding().qid == 0 && state().retained[0] &&
            int'(state().deficit[0]) == 4096 - 2 * max_bytes,
            "resume and replacement retain the visit without a second quantum");
    publish(1, 60, 1);
    await_opportunity();
    cycle(1);
    require(checks.latest.new_park[0] && binding().present && binding().qid == 1 &&
            !state().retained[0] && state().visit_open[0] &&
            int'(state().deficit[0]) == 4096 - 2 * max_bytes,
            "a resumed current visit can genuinely park again");
    drain();
  endtask

  task automatic parked_cursor(bit revisit_parked_class, fault_t fault = CLEAN);
    config_t policy = policy_for(DRR);
    int peer = revisit_parked_class ? 3 : 2;
    policy.quantum[0] = 4096;
    policy.queue_bucket[0] = bucket();
    boot(policy);
    publish(0, max_bytes);
    publish(0, max_bytes, 0, 1);
    publish(peer, 60);
    await_opportunity();
    cycle(1);
    require(binding().present && binding().qid == 4'(peer) &&
            state().visit_open[0] && !state().retained[0],
            "a fitting peer binds as the blocked visit parks");
    await_opportunity();
    require(state().head[0].present && state().depth[peer] == 0 &&
            state().queue_balance[0] < (32'(max_bytes) << 16) &&
            state().cursor[0] == 2'(peer + 1),
            "only the parked, token-blocked head remains");
    require(state().queue_balance[0] == (32'(max_bytes / 8 + 2) << 16),
            "known blocked balance at the original observation edge");
    for (int remaining_refills = max_bytes - (max_bytes / 8 + 2);
         remaining_refills > 1; remaining_refills--) begin
      cycle(1, '0, remaining_refills == max_bytes - (max_bytes / 8 + 2) ? fault : CLEAN);
      require(!binding().present && !state().retained[0] &&
              state().cursor[0] == 2'(peer + 1),
              "no eligible head and no new parking event preserve cursor");
    end
    publish(1, 60, 1);
    require(!binding().present && state().head[1].present &&
            state().queue_balance[0] == (32'(max_bytes) << 16),
            "the competitor becomes visible as the parked head reaches eligibility");
    cycle(1);
    require(binding().present && binding().qid == 0,
            "the saved cursor serves the formerly parked class before class one");
    await_opportunity();
    cycle(1);
    require(binding().present && binding().qid == 1, "class one follows class zero");
    drain();
    control(STOP);
  endtask

  task automatic never_visited();
    config_t policy = policy_for(DRR);
    policy.port_bucket[0] = bucket();
    boot(policy);
    publish(0, max_bytes);
    cycle();
    publish(1, max_bytes, 0, 1);
    publish(2, 60);
    while (!opportunity() || state().port_balance[0] < (32'd60 << 16)) cycle(1);
    cycle(1);
    require(binding().qid == 2 && binding().present && !state().visit_open[1] &&
            state().deficit[1] == 0, "token-blocked unvisited class has no parked credit");
    drain();
  endtask

  task automatic strict_offset(int high, int offset, fault_t fault = CLEAN);
    config_t policy = policy_for(STRICT_DRR);
    int low = (high + 1) % CLASSES;
    state_t old_state;
    record_t successor;
    policy.high_class[0] = 2'(high);
    policy.port_bucket[0] = bucket(8 * UNIT, 65535);
    boot(policy);
    publish(low, 136);
    cycle();
    if (offset != 2) publish(low, 65, 0, 1);
    if (offset == -1) publish(high, 60, 1, 0, fault == EARLY_BIND ? fault : CLEAN);
    else cycle(1, '0, fault inside {EARLY_BIND, TENTATIVE_DEBIT} ? fault : CLEAN);
    require(!binding().present && state().current[0].remaining == 16, "old remainder 17 forbids binding");

    old_state = state();
    case (offset)
      -1: begin
        cycle(1, '0, fault == STALE_STRICT ? fault : CLEAN);
        require(binding().present && binding().qid == 4'(high), "strict visible before opportunity wins");
        require(state().deficit == old_state.deficit && state().visit_open == old_state.visit_open &&
                state().cursor == old_state.cursor && state().retained == old_state.retained,
                "strict bind leaves lower scheduling state untouched");
      end
      0: begin
        publish(high, 60, 0);
        require(binding().present && binding().qid == 4'(low), "same-edge strict publication cannot bypass");
      end
      1: begin
        cycle(1);
        require(binding().present && binding().qid == 4'(low), "lower successor binds before late strict");
        successor = binding();
        publish(high, 60);
        cycle(0, '0, fault == REPLACE_SUCCESSOR ? fault : CLEAN);
        require(state().successor[0] == successor, "late strict cannot replace the bound successor");
      end
      2: begin
        publish(low, 65, 1);
        require(!binding().present && state().current[0].remaining == 15, "deferred head at remainder 16");
        cycle(1);
        require(binding().present && binding().qid == 4'(low), "binding permitted at remainder 15");
      end
      default: require(0, "strict arrival offset");
    endcase
    successor = state().successor[0];
    while (state().current[0].remaining > 1) cycle(1);
    repeat (5) begin
      old_state = state();
      cycle();
      require(!binding().present && state().successor[0] == successor &&
              state().deficit == old_state.deficit && state().cursor == old_state.cursor,
              "full window and stalled active EOF preserve visits and owner");
    end
    cycle(1);
    require(checks.latest.observed.accepted[0].final_beat &&
            checks.latest.observed.promoted[0] == successor && state().current[0].record == successor,
            "accepted final promotes the previously bound owner");
    cycle(1);
    require(checks.latest.observed.accepted[0].present &&
            checks.latest.observed.accepted[0].descriptor == successor.descriptor,
            "promoted owner can emit on the next edge");
    drain();
  endtask

  task automatic strict_load(bit capped);
    config_t policy = policy_for(STRICT_DRR);
    record_t offered;
    int strict_binds = 0;
    int low_binds = 0;
    if (capped) policy.queue_bucket[0] = bucket(UNIT / 2);
    boot(policy);
    publish(1, 136);
    cycle();
    publish(1, 65, 0, 1);
    publish(0, capped ? max_bytes : 60);
    cycle(1);
    for (int edge_id = 0; edge_id < (capped ? 2 * max_bytes : 128); edge_id++) begin
      offered = '0;
      if (state().depth[0] <= 1) offered = publication(0, capped ? max_bytes : 60);
      cycle(1, offered);
      if (binding().present) begin
        if (binding().qid == 0) strict_binds++;
        else low_binds++;
      end
      if (capped && low_binds != 0) break;
    end
    require(strict_binds > 0 && (capped ? low_binds > 0 : low_binds == 0),
            "strict-only window or cap-created lower opportunity");
    $display("STRICT_WINDOW capped=%0d strict=%0d lower=%0d", capped, strict_binds, low_binds);
    drain();
  endtask

  task automatic token_threshold(int rate, int enabled, int limiting,
                                 fault_t fault = CLEAN, bit reset_at_threshold = 0);
    config_t policy = policy_for(RR);
    int target_edge = profile == 0 ? 187 : 11;
    int second_bytes = rate == UNIT / 4 ? 66 : (profile == 0 ? 89 : 69);
    int first_bytes = max_bytes + (rate * target_edge) / UNIT - second_bytes - 64;
    int first_beats = (first_bytes + 7) / 8;
    int unsigned q_before;
    int unsigned p_before;
    int unsigned threshold = 65 * UNIT;
    int unsigned fractional_balance = 64 * UNIT + (rate * target_edge) % UNIT;
    bit [LANES-1:0] ready;
    if (enabled[0]) policy.queue_bucket[0] = bucket(rate, max_bytes + int'(!limiting[0]));
    if (enabled[1]) policy.port_bucket[0] = bucket(rate, max_bytes + int'(!limiting[1]));
    boot(policy);
    publish(0, first_bytes);
    cycle();
    require(int'(binding().metadata.bytes) == first_bytes, "token witness first charge on edge zero");
    for (int edge_id = 1; edge_id < target_edge - 1; edge_id++) begin
      ready = LANES'(edge_id < first_beats);
      if (edge_id == target_edge - 2) publish(0, second_bytes, ready, 1);
      else cycle(ready);
      require(!binding().present, "second head supplied only for planned edge");
    end
    publish(0, 65, 1);
    require(int'(binding().metadata.bytes) == second_bytes &&
            checks.latest.observed.accepted[0].final_beat &&
            int'(state().current[0].remaining) == (second_bytes + 7) / 8,
            "charge and old-final acceptance promote the second frame");
    q_before = state().queue_balance[0];
    p_before = state().port_balance[0];
    if (enabled[0]) require(q_before == fractional_balance + (limiting[0] ? 0 : UNIT),
                            "hand-computed queue pre-edge balance");
    if (enabled[1]) require(p_before == fractional_balance + (limiting[1] ? 0 : UNIT),
                            "hand-computed port pre-edge balance");
    cycle(1, '0, fault);
    require(!binding().present, "pre-edge fractional balance blocks before refill");
    if (reset_at_threshold) begin
      boot(policy);
      require((!enabled[0] || state().queue_balance[0] == (32'(policy.queue_bucket[0].capacity) << 16)) &&
              (!enabled[1] || state().port_balance[0] == (32'(policy.port_bucket[0].capacity) << 16)),
              "RUN restart initializes enabled balances to full");
      publish(0, 65);
      require(!binding().present && state().head[0].descriptor == 0,
              "reset permits reused descriptor and tag, with deferred visibility");
      cycle();
      require(binding().present && binding().descriptor == 0, "first selection after reset");
      drain();
      return;
    end
    q_before = state().queue_balance[0];
    p_before = state().port_balance[0];
    if (limiting[0]) require(q_before == threshold, "queue reaches exact threshold");
    if (limiting[1]) require(p_before == threshold, "port reaches exact threshold");
    cycle(1);
    require(binding().present && binding().metadata.bytes == 65, "new open opportunity binds at equality");
    if (enabled[0]) require(state().queue_balance[0] == q_before - threshold + 32'(rate),
                            "atomic queue debit then refill");
    if (enabled[1]) require(state().port_balance[0] == p_before - threshold + 32'(rate),
                            "atomic port debit then refill");
    repeat (20) cycle();
    drain();
  endtask

  task automatic one_lsb();
    config_t policy = policy_for(RR);
    policy.queue_bucket[0] = bucket(257);
    boot(policy);
    publish(0, max_bytes - 64);
    cycle();
    for (int edge_id = 1; edge_id < 255; edge_id++) begin
      if (edge_id == 254) publish(0, 65, 1);
      else cycle(1);
    end
    require(state().queue_balance[0] == 65 * UNIT - 1, "255 times 257 leaves one LSB below");
    cycle();
    require(!binding().present, "one-LSB-short frame is blocked with a slot open");
    cycle();
    require(binding().present && binding().metadata.bytes == 65, "refilled one-LSB neighbor binds");
    drain();
  endtask

  task automatic debit_witness(fault_t fault = CLEAN);
    config_t policy = policy_for(RR);
    int unsigned initial_balance = 32'hffff0000;
    policy.port_bucket[0] = bucket(8 * UNIT, 65535);
    policy.queue_bucket[0] = '{0, 0, 0};
    boot(policy);
    cycle(0, '0, fault == LOSE_CARRY ? fault : CLEAN);
    require(state().port_balance[0] == initial_balance, "widened saturating carry at 65,535 bytes");
    publish(0, 65);
    cycle(0, '0, fault inside {OMIT_DEBIT, DOUBLE_DEBIT, CROSS_LANE, OMIT_LAST_BIND} ? fault : CLEAN);
    require(state().port_balance[0] == initial_balance - 57 * UNIT &&
            state().queue_balance[0] == 0, "single enabled debit and inactive zero settings");
    repeat (31) cycle();
    require(state().port_balance[0] == initial_balance, "long output stalls neither debit nor refund");
    repeat (8) cycle(1);
    cycle(1, '0, fault == LATE_DEBIT ? fault : CLEAN);
    require(state().port_balance[0] == initial_balance, "final acceptance does not charge");
    drain();

    if (fault == OMIT_LAST_BIND) return;

    policy.port_bucket[0] = bucket(1);
    control(STOP);
    control(CONFIGURE, policy);
    control(START);
    publish(0, 60);
    cycle();
    require(state().port_balance[0] == (32'(max_bytes - 60) << 16) + 1,
            "minimum positive rate refills one LSB");
    drain();
  endtask

  task automatic balanced_rr();
    int eligible[LANES];
    int contested[LANES];
    int dispatches[LANES];
    int missed[LANES];
    record_t offered;
    int next_queue;
    int qid;
    boot(policy_for(RR));
    for (int lane = 0; lane < lanes; lane++) publish(CLASSES * lane, 136);
    cycle();
    for (int lane = 0; lane < lanes; lane++) begin
      publish(CLASSES * lane, 60);
      publish(CLASSES * lane + 1, 60, 0, 1);
    end
    repeat (640) begin
      offered = '0;
      for (int offset = 0; offset < 2 * lanes; offset++) begin
        int pair = (next_queue + offset) % (2 * lanes);
        qid = (pair / 2) * CLASSES + pair % 2;
        if (state().depth[qid] == 0) begin
          offered = publication(qid, 60, 1'(pair));
          if (offered.present) begin
            next_queue = (pair + 1) % (2 * lanes);
            break;
          end
        end
      end
      cycle(all_ports, offered);
      for (int lane = 0; lane < lanes; lane++) begin
        int candidates = $countones(checks.model.decision.eligible[lane]);
        if (checks.model.decision.opportunity[lane] && candidates != 0) begin
          eligible[lane]++;
          if (candidates > 1) contested[lane]++;
          if (!binding(lane).present) missed[lane]++;
        end
        if (binding(lane).present) dispatches[lane]++;
      end
    end
    for (int lane = 0; lane < lanes; lane++) begin
      require(contested[lane] > 0 && missed[lane] == 0 && dispatches[lane] == eligible[lane],
              "balanced RR services every eligible slot opportunity");
      $display("RR_WINDOW profile=%0d lane=%0d edges=640 eligible=%0d contested=%0d dispatches=%0d missed=%0d",
               profile, lane, eligible[lane], contested[lane], dispatches[lane], missed[lane]);
    end
    drain();
    control(STOP);
  endtask

  task automatic sustained_drr();
    config_t policy = policy_for(DRR);
    int visits[2];
    longint signed service[2];
    longint signed scaled_difference;
    longint signed scaled_bound;
    longint unsigned bound_at_start[2];
    longint unsigned delivered_at_start[2];
    int length_index = 0;
    int selected_queue;
    int lengths[4] = '{60, 65, 64, 67};
    record_t offered;
    state_t window_start;
    state_t old_state;
    state_t window_end;
    policy.quantum[0] = 64;
    policy.quantum[1] = 128;
    boot(policy);
    publish(3, 136);
    cycle();
    for (int qid = 0; qid < 2; qid++) begin
      publish(qid, 60);
      publish(qid, 65, 0, 1);
      visits[qid] = 0;
    end
    cycle(1);
    window_start = state();
    for (int qid = 0; qid < 2; qid++) begin
      bound_at_start[qid] = checks.bound_bytes[qid];
      delivered_at_start[qid] = checks.delivered_bytes[qid];
    end
    repeat (640) begin
      old_state = state();
      require(old_state.depth[0] != 0 && old_state.depth[1] != 0, "sustained DRR backlog");
      offered = '0;
      if (old_state.depth[0] <= 1 || old_state.depth[1] <= 1) begin
        selected_queue = old_state.depth[0] <= 1 ? 0 : 1;
        offered = publication(selected_queue, lengths[length_index % 4], length_index[0]);
        require(offered.present, "capacity for sustained DRR replacement");
        length_index++;
      end
      cycle(1, offered);
      if (checks.model.decision.visit[0] inside {NEW_BIND, NEW_MISS} &&
          checks.model.decision.visited_qid[0] < 2)
        visits[checks.model.decision.visited_qid[0][0]]++;
    end
    window_end = state();
    for (int qid = 0; qid < 2; qid++) begin
      longint unsigned bound = checks.bound_bytes[qid] - bound_at_start[qid];
      longint unsigned delivered = checks.delivered_bytes[qid] - delivered_at_start[qid];
      longint unsigned initial_pending = bound_at_start[qid] - delivered_at_start[qid];
      longint unsigned ending_pending = checks.bound_bytes[qid] - checks.delivered_bytes[qid];
      int complete_visits = visits[qid] + int'(window_start.visit_open[qid]) -
                            int'(window_end.visit_open[qid]);
      service[qid] = longint'(bound);
      require(bound + initial_pending == delivered + ending_pending,
              "DRR interval binding and delivery reconcile with outstanding bytes");
      require(visits[qid] > 2 && bound > 0 &&
              bound + longint'(window_end.deficit[qid]) ==
              longint'(visits[qid] * int'(policy.quantum[qid])) + longint'(window_start.deficit[qid]),
              "finite-window added credit equals bound bytes plus residual");
      $display("DRR_WINDOW profile=%0d q=%0d edges=640 quantum=%0d new_visits=%0d complete_visits=%0d initially_open=%0d finally_open=%0d bound=%0d delivered=%0d residual_start=%0d residual_end=%0d in_flight_start=%0d in_flight_end=%0d",
               profile, qid, policy.quantum[qid], visits[qid], complete_visits,
               window_start.visit_open[qid], window_end.visit_open[qid], bound, delivered,
               window_start.deficit[qid], window_end.deficit[qid], initial_pending, ending_pending);
    end
    // Under persistent two-class backlog, no shaping and a progressing
    // sink, new visits alternate. Endpoints can cut through a visit.
    // With 0 <= deficit <= quantum + max_frame - 1 the normalized byte
    // difference is bounded by one visit plus both residual ranges.
    require(visits[0] - visits[1] inside {[-1:1]}, "alternating DRR visits");
    scaled_difference = service[0] * 128 - service[1] * 64;
    scaled_bound = 64 * 128 + (longint'(max_bytes) + 63) * 128 +
                             (longint'(max_bytes) + 127) * 64;
    require(scaled_difference >= -scaled_bound && scaled_difference <= scaled_bound,
            "finite-window weighted DRR binding bound");
    $display("DRR_SERVICE profile=%0d scaled_difference=%0d scaled_bound=%0d",
             profile, scaled_difference, scaled_bound);
    drain();
  endtask

  task automatic reset_and_shutdown(fault_t fault = CLEAN);
    config_t policy = policy_for(RR);
    record_t old;
    record_t replacement;
    policy.port_bucket[0] = bucket(UNIT / 2);
    boot(policy);
    old = publication(0, 65);
    cycle(0, old);
    publish(0, 60, 0, 1);
    cycle();
    require(state().current[0].record == old && state().successor[0].present,
            "reset commits with two occupied slots");
    require(checks.shutdown_alarm() == "NONEMPTY_SHUTDOWN", "nonempty shutdown must fail");
    if (fault == CLEAN) $display("DETECTOR_PASS fault=SHUTDOWN alarm=NONEMPTY_SHUTDOWN");
    boot(policy, fault);
    require(checks.shutdown_alarm() == "", "empty shutdown neighbor");
    require(state().port_balance[0] == (32'(max_bytes) << 16) &&
            state().cursor[0] == 0 && state().visit_open == 0 && state().deficit == 0,
            "reset and RUN restart state");
    replacement = publication(0, 129);
    require(replacement.descriptor == old.descriptor && replacement.metadata.tag == old.metadata.tag &&
            replacement.metadata != old.metadata, "reused ID and tag carry distinctive new metadata");
    cycle(0, replacement);
    require(!binding().present, "new epoch publication keeps next-edge visibility");
    cycle();
    require(binding() == replacement, "reused descriptor and opaque tag with clean selection");
    drain();
  endtask

  virtual task body();
    int unsigned arithmetic_example = 64 * UNIT + 3 * UNIT / 4 + UNIT / 2;
    require(arithmetic_example == 65 * UNIT + UNIT / 4, "arithmetic-only 64.75 + 0.5");
    rr_sweep();
    for (int count = 0; count <= lanes; count++) parallel_edge(count);
    for (int stalled = 0; stalled < lanes; stalled++) begin
      parallel_edge(lanes, stalled);
      for (int count = 0; count < lanes; count++) stalled_cross(stalled, count);
    end
    descriptor_order(1, 1);
    descriptor_order(1, 0);
    descriptor_order(2, 1);
    descriptor_order(2, 0);
    drr_threshold();
    drr_replace();
`ifndef SCHEDULER_PRODUCTION
    drr_replace(BEAT_CREDIT);
    drr_replace(CLEAR_REPLACEMENT);
`endif
    drr_bound();
    park(1);
`ifndef SCHEDULER_PRODUCTION
    park(1, 0, EXTRA_QUANTUM);
`endif
    park(0);
    park(1, 1);
`ifdef SCHEDULER_PRODUCTION
    park_without_peer();
    park_with_peer(1);
    park_with_peer(0);
    resume_and_repark();
    parked_cursor(1);
`endif
    never_visited();
    strict_with_parked_peer();
    for (int high = 0; high < CLASSES; high++) strict_offset(high, -1);
    strict_offset(0, 0);
    strict_offset(0, 1);
    strict_offset(0, 2);
`ifndef SCHEDULER_PRODUCTION
    strict_offset(0, 1, REPLACE_SUCCESSOR);
    strict_offset(0, 0, EARLY_BIND);
    strict_offset(0, 0, TENTATIVE_DEBIT);
`endif
    strict_load(0);
    strict_load(1);
    token_threshold(UNIT / 4, 1, 1);
    token_threshold(UNIT / 2, 2, 2);
    token_threshold(UNIT / 4, 3, 3);
    token_threshold(UNIT / 4, 3, 1);
    token_threshold(UNIT / 4, 3, 2);
`ifndef SCHEDULER_PRODUCTION
    token_threshold(UNIT / 4, 3, 3, POST_REFILL);
`endif
    token_threshold(UNIT / 4, 1, 1, CLEAN, 1);
    one_lsb();
    debit_witness();
`ifndef SCHEDULER_PRODUCTION
    debit_witness(OMIT_DEBIT);
    debit_witness(LATE_DEBIT);
    debit_witness(DOUBLE_DEBIT);
    debit_witness(LOSE_CARRY);
    debit_witness(CROSS_LANE);
    debit_witness(OMIT_LAST_BIND);
`endif
    balanced_rr();
    sustained_drr();
    reset_and_shutdown();
`ifndef SCHEDULER_PRODUCTION
    reset_and_shutdown(STALE_RESET);
`endif
    for (int prior_mode = 0; prior_mode < 3; prior_mode++)
      for (int next_mode = 0; next_mode < 3; next_mode++)
        cursor_restart(mode_t'(prior_mode), mode_t'(next_mode));
`ifndef SCHEDULER_PRODUCTION
    cursor_restart(RR, STRICT_DRR, CLEAR_IDLE_CURSOR);
`endif
    for (int lane = 0; lane < lanes; lane++) retire_and_bind(lane);
`ifndef SCHEDULER_PRODUCTION
    retire_and_bind(0, DUPLICATE_SLOT_WRITE);
`endif
    control(STOP);
  endtask
endclass

`ifdef SCHEDULER_PRODUCTION
class scheduler_adapter_witness extends scheduler_directed;
  virtual task body();
    descriptor_order(1, 1);
    retire_and_bind(lanes - 1);
    control(STOP);
  endtask
endclass
`endif

`ifdef SCHEDULER_PRODUCTION
class scheduler_parked_cursor_witness extends scheduler_directed;
  virtual task body();
    parked_cursor(!$test$plusargs("SCHED_PARKED_CURSOR_NEIGHBOR"));
  endtask
endclass
`endif

`ifdef SCHEDULER_PRODUCTION
class scheduler_mutation_witness extends scheduler_directed;
  string mutation;

  task automatic debit_target(bit queue_only, fault_t fault);
    config_t policy = policy_for(RR);
    if (queue_only) policy.queue_bucket[0] = bucket();
    else policy.port_bucket[0] = bucket();
    boot(policy);
    publish(0, 65);
    cycle(0, '0, fault);
    drain();
  endtask

  task automatic singleton(mode_t mode, int qid = 0);
    boot(policy_for(mode));
    publish(qid, 60);
    cycle();
    require(binding().present, "singleton neighbor binds and drains the queue");
  endtask

  task automatic ordinary_successor();
    boot(policy_for(RR));
    publish(0, 128);
    cycle();
    publish(1, 60);
    cycle();
    require(binding().present && binding().qid == 1 &&
            state().current[0].remaining == 16 && state().successor[0].present,
            "sole successor writes at sixteen beats without a concurrent retirement");
  endtask

  task automatic legal_neighbor();
    case (mutation)
      "rr-wrap": rr_point(0, 3, 1);
      "resume-quantum": drr_replace();
      "singleton-empty", "lost-current": singleton(DRR);
      "post-refill", "port-debit": debit_target(1, CLEAN);
      "queue-debit", "saturation-carry": debit_target(0, CLEAN);
      "post-edge-window", "duplicate-slot", "wrong-slot": ordinary_successor();
      "stale-strict": strict_offset(0, 0);
      "run-cursor": singleton(RR, 3);
      "repeated-park": begin
        parked_cursor(0);
        return;
      end
      "spurious-current": singleton(RR);
      default: `uvm_fatal("CONFIG", "No legal mutation neighbor selected")
    endcase
    drain();
    control(STOP);
  endtask

  virtual task body();
    if ($test$plusargs("SCHED_RTL_NEIGHBOR")) begin
      legal_neighbor();
      return;
    end
    case (mutation)
      "rr-wrap": rr_point(0, 3, 3, WRONG_RR);
      "resume-quantum": park(1, 0, EXTRA_QUANTUM);
      "singleton-empty": drr_replace(CLEAR_REPLACEMENT);
      "post-refill": token_threshold(UNIT / 4, 3, 3, POST_REFILL);
      "queue-debit": debit_target(1, WRONG_QUEUE_DEBIT);
      "port-debit": debit_target(0, WRONG_PORT_DEBIT);
      "saturation-carry": debit_witness(LOSE_CARRY);
      "post-edge-window": strict_offset(0, 0, EARLY_BIND);
      "stale-strict": strict_offset(0, -1, STALE_STRICT);
      "run-cursor": cursor_restart(RR, RR, RESET_RUN_CURSOR);
      "duplicate-slot": retire_and_bind(0, DUPLICATE_SLOT_WRITE);
      "wrong-slot": retire_and_bind(0, WRONG_SLOT_RTL);
      "repeated-park": begin
        parked_cursor(1, REPEATED_PARK);
        return;
      end
      "lost-current": drr_replace(LOST_CURRENT);
      "spurious-current": begin
        boot(policy_for(DRR));
        publish(0, 60);
        cycle(0, '0, SPURIOUS_CURRENT);
      end
      default: `uvm_fatal("CONFIG", "No mutation witness selected")
    endcase
    drain();
    control(STOP);
  endtask
endclass
`endif
