class scheduler_stress extends scheduler_sequence;
  virtual task body();
    if ($test$plusargs("SCHED_DEPTH_SWEEP")) begin
      full_queue_depths();
      return;
    end
    if ($test$plusargs("SCHED_NUMERIC_SWEEP")) begin
      numeric_endpoints();
      metadata_endpoints();
      return;
    end
    full_descriptors();
    shaped_stalls();
  endtask

  task automatic full_queue_depths();
    config_t policy;
    record_t offered;
    for (int qid = 0; qid < lanes * CLASSES; qid++) begin
      policy = policy_for(RR);
      policy.queue_bucket[qid] = bucket(UNIT / 2);
      boot(policy);
      publish(qid, max_bytes);
      cycle();
      drain();
      // The large next head needs a full bucket. Retiring the priming
      // frame returns its descriptor before the entire pool fills this FIFO.
      publish(qid, max_bytes);
      for (int index = 1; index < descriptor_count(profile); index++) begin
        offered = publication(qid, 60, index[0]);
        require(offered.present, "descriptor available until the FIFO reaches its maximum");
        offered.metadata.tag = 16'(index * 257);
        cycle(0, offered);
      end
      require(int'(state().depth[qid]) == descriptor_count(profile) &&
              $countones(descriptors) == descriptor_count(profile) &&
              state().current == '0 && state().successor == '0,
              "the token-blocked queue can hold the entire physical descriptor pool");
      $display("SCHED_STRESS_DEPTH profile=%0d qid=%0d depth=%0d reset_at_capacity=1",
               profile, qid, descriptor_count(profile));
    end
    boot(policy_for(RR));
    publish(0, 65, 0, 1);
    drain();
    control(STOP);
  endtask

  task automatic numeric_endpoints();
    config_t policy = policy_for(RR);
    int rates[3] = '{8 * UNIT, 8 * UNIT - 1, 8 * UNIT};
    int capacities[3] = '{65535, 32768, max_bytes};
    int quanta[3] = '{4096, 4095, 4096};
    int upper_length = profile == 0 ? 1024 : 128;
    boot(policy);
    control(STOP);
    foreach (rates[image]) begin
      for (int lane = 0; lane < lanes; lane++)
        policy.port_bucket[lane] = bucket(rates[image], capacities[image]);
      for (int qid = 0; qid < lanes * CLASSES; qid++) begin
        policy.quantum[qid] = 13'(quanta[image]);
        policy.queue_bucket[qid] = bucket(rates[image], capacities[image]);
      end
      control(CONFIGURE, policy);
      control(START);
      for (int qid = 0; qid < lanes * CLASSES; qid++) begin
        publish(qid, 60);
        drain();
      end
      control(STOP);
    end

    policy = policy_for(DRR);
    for (int qid = 0; qid < lanes * CLASSES; qid++) policy.quantum[qid] = 4096;
    boot(policy);
    for (int qid = 0; qid < lanes * CLASSES; qid++) begin
      for (int length = 64; length <= 65; length++) begin
        publish(qid, length);
        publish(qid, 60, 0, 1);
        require(binding(qid / CLASSES).present &&
                int'(state().deficit[qid]) == 4096 - length,
                "full-size quantum leaves the precise residual after a replacement");
        drain();
      end
      publish(qid, upper_length - 1);
      publish(qid, upper_length, 0, 1);
      drain();
    end
    control(STOP);
    $display("SCHED_STRESS_NUMERIC profile=%0d queues=%0d configs=3",
             profile, lanes * CLASSES);
  endtask

  task automatic metadata_endpoints();
    record_t offered;
    boot(policy_for(RR));
    for (int lane = 0; lane < lanes; lane++) begin
      for (int index = 0; index < 6; index++) begin
        offered = publication(lane * CLASSES, 60, index[0]);
        require(offered.present, "metadata sweep uses an available descriptor");
        offered.metadata.tag = (index < 2 || index >= 4) ? 16'hffff : 16'h0000;
        cycle(0, offered);
      end
      require(state().current[lane].record.present && state().successor[lane].present &&
              int'(state().depth[lane * CLASSES]) == 4,
              "both physical slots and the queued cache will receive both tag endpoints");
      drain();
    end
    control(STOP);
  endtask

  task automatic full_descriptors();
    record_t offered;
    config_t policy = policy_for(RR);
    for (int qid = 0; qid < lanes * CLASSES; qid++) policy.quantum[qid] = 4096;
    boot(policy);
    for (int lane = 0; lane < lanes; lane++) publish(CLASSES * lane + 3, 136);
    cycle();
    for (int index = lanes; index < descriptor_count(profile); index++) begin
      offered = publication(0, 60, index[0]);
      require(offered.present, "pre-edge descriptor allocation through full capacity");
      offered.metadata.tag = 16'(index * 257);
      cycle(0, offered);
    end
    require($countones(descriptors) == descriptor_count(profile) &&
            int'(state().depth[0]) == descriptor_count(profile) - lanes,
            "every descriptor is held, with a deep FIFO behind lane zero");
    repeat (73) cycle();
    drain();
    control(STOP);
    $display("SCHED_STRESS_CAPACITY profile=%0d live=%0d deepest=%0d",
             profile, descriptor_count(profile), descriptor_count(profile) - lanes);
  endtask

  task automatic shaped_stalls();
    config_t policy = policy_for(RR);
    record_t offered;
    bit [LANES-1:0] ready;
    int qid;
    int length;
    int unsigned choice;
    int unsigned start_edges = checks.run_edges;
    int unsigned start_finals = checks.final_count;
    int unsigned peak_queue[QUEUES];
    int unsigned peak_port[LANES];
    generator = 32'h639d15f7;
    for (int lane = 0; lane < lanes; lane++) begin
      policy.port_bucket[lane] = bucket(lane[0] ? 5 * UNIT / 2 : 8 * UNIT, 65535);
      for (int cls = 0; cls < CLASSES; cls++) begin
        policy.quantum[CLASSES * lane + cls] = 4095;
        policy.queue_bucket[CLASSES * lane + cls] = bucket(4 * UNIT - 1, 65535 - cls);
      end
    end
    boot(policy);
    for (int tick = 0; tick < 4096; tick++) begin
      for (int lane = 0; lane < lanes; lane++)
        ready[lane] = (tick + 61 * lane) % 509 >= 257;
      ready &= all_ports;
      choice = next_random();
      qid = int'(choice[7:0]) % (lanes * CLASSES);
      length = 60 + int'(choice[27:16]) % (max_bytes - 59);
      offered = state().depth[qid] < 4 ? publication(qid, length, choice[8]) : '0;
      if (offered.present) begin
        offered.metadata.tag = 16'(choice);
        offered.metadata.ingress = 2'(int'(choice[11:10]) % lanes);
        offered.metadata.ecn = choice[13:12];
        offered.metadata.mark = offered.metadata.ecn inside {1, 2} && choice[14];
      end
      cycle(ready, offered);
      for (int lane = 0; lane < lanes; lane++) begin
        if (checks.port_debt[lane] > longint'(peak_port[lane]))
          peak_port[lane] = 32'(checks.port_debt[lane]);
        for (int cls = 0; cls < CLASSES; cls++) begin
          int queue_id = CLASSES * lane + cls;
          if (checks.queue_debt[queue_id] > longint'(peak_queue[queue_id]))
            peak_queue[queue_id] = 32'(checks.queue_debt[queue_id]);
        end
      end
    end
    require(checks.run_edges - start_edges == 4096, "shaped stall stress RUN edges");
    drain();
    control(STOP);
    require(checks.final_count > start_finals, "shaped stall stress delivered frames");
    for (int lane = 0; lane < lanes; lane++) begin
      $display("SCHED_STRESS_PORT profile=%0d lane=%0d interval_debt_q16=%0d capacity=%0d",
               profile, lane, peak_port[lane], policy.port_bucket[lane].capacity);
      for (int cls = 0; cls < CLASSES; cls++) begin
        int queue_id = CLASSES * lane + cls;
        $display("SCHED_STRESS_QUEUE profile=%0d qid=%0d interval_debt_q16=%0d capacity=%0d",
                 profile, queue_id, peak_queue[queue_id], policy.queue_bucket[queue_id].capacity);
      end
    end
    $display("SCHED_STRESS_STALL profile=%0d sampled_stimulus=4096 drained_frames=%0d",
             profile, checks.final_count - start_finals);
  endtask
endclass
