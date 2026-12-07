class scheduler_stress extends scheduler_sequence;
  virtual task body();
    full_descriptors();
    shaped_stalls();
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
