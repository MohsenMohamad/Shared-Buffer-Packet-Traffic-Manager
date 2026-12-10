  function automatic int resume_class(int lane);
    return 1 + lane % 3;
  endfunction

  function automatic int priority_class(int lane);
    return (resume_class(lane) + 1) % CLASSES;
  endfunction

  task automatic check_restarted_selection(mode_t mode, state_t idle_state);
    record_t rivals[LANES];
    record_t rotated_winners[LANES];
    record_t strict_winners[LANES];
    int rotated_class;
    int rival_class;
    int high_class;

    // A 17-beat active frame closes the successor window while the caller
    // supplies contenders. Its singleton grant preserves the seeded cursor.
    for (int lane = 0; lane < lanes; lane++) begin
      int priming_class = mode == STRICT_DRR ? priority_class(lane) : resume_class(lane) - 1;
      publish(CLASSES * lane + priming_class, 136);
    end
    cycle();
    require(state().cursor == idle_state.cursor, "priming grants preserve each saved cursor");

    for (int lane = 0; lane < lanes; lane++) begin
      rotated_class = resume_class(lane);
      high_class = priority_class(lane);
      rival_class = mode == STRICT_DRR && high_class == 0 ? 1 : 0;
      rivals[lane] = publication(CLASSES * lane + rival_class, 64);
      require(rivals[lane].present, "restart rival ownership");
      cycle(0, rivals[lane]);
      rotated_winners[lane] = publication(CLASSES * lane + rotated_class, 60 + lane, 1);
      require(rotated_winners[lane].present, "restart cursor contender ownership");
      cycle(0, rotated_winners[lane]);
      if (mode == STRICT_DRR) begin
        strict_winners[lane] = publication(CLASSES * lane + high_class, 61);
        require(strict_winners[lane].present, "restart strict contender ownership");
        cycle(0, strict_winners[lane]);
      end
    end

    cycle(all_ports);
    for (int lane = 0; lane < lanes; lane++)
      require(!binding(lane).present, "competitors wait for the old 17-beat boundary");
    cycle();
    if (mode == STRICT_DRR) begin
      for (int lane = 0; lane < lanes; lane++)
        require(binding(lane) == strict_winners[lane], "strict wins over both lower contenders");
      require(state().cursor == idle_state.cursor, "strict service preserves all saved cursors");
      repeat (16) cycle(all_ports);
      cycle();
    end
    for (int lane = 0; lane < lanes; lane++) begin
      require(binding(lane) == rotated_winners[lane] &&
              state().head[rivals[lane].qid] == rivals[lane],
              "saved cursor selects the hand-predicted complete old head");
      require(state().cursor[lane] == 2'(resume_class(lane) + 1),
              "singleton dispatch advances only its egress cursor");
    end
  endtask

  task automatic cursor_restart(mode_t old_mode, mode_t new_mode, fault_t fault = CLEAN);
    config_t policy = policy_for(old_mode);
    state_t idle_state = '0;
    for (int lane = 0; lane < lanes; lane++) begin
      policy.high_class[lane] = 2'(priority_class(lane));
      idle_state.cursor[lane] = 2'(resume_class(lane));
    end
    boot(policy);
    require(state().cursor == '0, "hardware reset initializes all cursors");
    for (int lane = 0; lane < lanes; lane++)
      publish(CLASSES * lane + resume_class(lane) - 1, 60, all_ports);
    drain();
    require(state().cursor == idle_state.cursor && state().deficit == '0 &&
            state().visit_open == '0, "idle cursors are nonzero after mapped singleton dispatches");

    control(STOP, '0, fault == RESET_RUN_CURSOR ? fault : CLEAN);
    require(!state().run && state().cursor == idle_state.cursor, "idle STOP preserves cursors");
    if (old_mode != new_mode) begin
      for (int lane = 0; lane < lanes; lane++) begin
        policy.mode[lane] = new_mode;
        control(CONFIGURE, policy, lane == 1 ? fault : CLEAN);
        require(state().cursor == idle_state.cursor, "each idle mode write preserves all cursors");
      end
    end
    control(START);
    require(state().run && state().cursor == idle_state.cursor && state().deficit == '0 &&
            state().visit_open == '0, "RUN restart preserves cursors with empty visit state");
    check_restarted_selection(new_mode, idle_state);
    drain();
    if (fault == CLEAN)
      $display("CURSOR_RESTART_PASS from=%s to=%s lanes=%0d", old_mode.name(), new_mode.name(), lanes);
  endtask

  task automatic retire_and_bind(int lane, fault_t fault = CLEAN);
    config_t policy = policy_for(RR);
    int qid = CLASSES * lane;
    bit [LANES-1:0] ready = LANES'(1 << lane);
    record_t old_frame;
    record_t new_frame;
    sampled_t handoff_edge;
    transfer_t old_final;
    transfer_t new_first;
    slot_t new_active;
    boot(policy);
    old_frame = publication(qid, 64);
    require(old_frame.present, "retire-bind old owner");
    cycle(0, old_frame);
    cycle();
    repeat (6) cycle(ready);
    new_frame = publication(qid + 1, 129, 1);
    require(new_frame.present, "retire-bind new owner");
    cycle(ready, new_frame);
    require(!binding(lane).present && state().current[lane].remaining == 1 &&
            !state().successor[lane].present, "new head becomes visible beside the old final");

    cycle(ready, '0, fault);
    handoff_edge = checks.latest.observed;
    old_final = '{1, 1, old_frame.descriptor};
    new_first = '{1, 0, new_frame.descriptor};
    new_active = '{new_frame, 8'(frame_beats(new_frame))};
    require(handoff_edge.accepted[lane] == old_final &&
            handoff_edge.binding[lane] == new_frame && handoff_edge.slot_write[lane] == new_frame &&
            handoff_edge.promoted[lane] == new_frame, "final accepts the old owner and captures the complete new owner");
    require(state().current[lane] == new_active &&
            !state().successor[lane].present && !descriptors[old_frame.descriptor] &&
            descriptors[new_frame.descriptor], "new owner settles active and old owner retires");
    cycle(ready);
    require(checks.latest.observed.accepted[lane] == new_first &&
            int'(state().current[lane].remaining) == frame_beats(new_frame) - 1,
            "new owner accepts its first beat on the following edge");
    drain();
  endtask
