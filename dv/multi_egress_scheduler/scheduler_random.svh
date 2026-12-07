class scheduler_random extends scheduler_sequence;
  int unsigned seed;

  function new(string name = "scheduler_random");
    super.new(name);
  endfunction

  function automatic config_t random_policy(int epoch);
    config_t policy = default_policy(profile);
    int unsigned choice;
    // Keep fractional rates in both geometries. Primary packets and pools
    // are larger, so use higher rates to keep the explicit drain practical.
    int slower_rate = profile == 0 ? 2 * UNIT + UNIT / 4 : UNIT / 4;
    int faster_rate = profile == 0 ? 4 * UNIT + UNIT / 2 : UNIT / 2;
    for (int lane = 0; lane < lanes; lane++) begin
      choice = next_random();
      policy.mode[lane] = mode_t'((epoch + lane) % 3);
      policy.high_class[lane] = choice[1:0];
      if (choice[2] || epoch == 3)
        policy.port_bucket[lane] = bucket(choice[3] ? slower_rate : faster_rate);
      for (int c = 0; c < CLASSES; c++) begin
        int qid = lane * CLASSES + c;
        choice = next_random();
        case (choice[1:0])
          0: policy.quantum[qid] = 64;
          1: policy.quantum[qid] = 128;
          2: policy.quantum[qid] = 4096;
          default: policy.quantum[qid] = 13'(max_bytes);
        endcase
        if (choice[2]) policy.queue_bucket[qid] = bucket(choice[3] ? slower_rate : faster_rate);
      end
    end
    return policy;
  endfunction

  function automatic int random_length(int unsigned choice);
    case (choice[2:0])
      0: return 60;
      1: return 64;
      2: return 65;
      3: return 66;
      4: return 136;
      5: return max_bytes;
      default: return 60 + int'((choice >> 4) % (32'(max_bytes) - 59));
    endcase
  endfunction

  task automatic random_edges(int epoch);
    int unsigned choice;
    state_t old_state;
    record_t frame;
    bit [LANES-1:0] ready;
    int lane;
    int c;
    int qid;
    for (int edge_id = 0; edge_id < 512; edge_id++) begin
      old_state = state();
      choice = next_random();
      for (int port_id = 0; port_id < lanes; port_id++)
        ready[port_id] = (choice[port_id +: 3] != 0) &&
                         !(port_id == epoch % lanes && edge_id % 103 < 31);
      ready &= all_ports;
      frame = '0;
      if (choice[18:16] != 0) begin
        lane = int'(choice[21:20]) % lanes;
        c = int'(choice[23:22]);
        if (choice[24] && configured.mode[lane] == STRICT_DRR)
          c = int'(configured.high_class[lane]);
        if (choice[25] && old_state.retained[lane]) c = int'(old_state.cursor[lane]);
        qid = CLASSES * lane + c;
        if (old_state.depth[qid] < (choice[26] ? 2 : 4))
          frame = publication(qid, random_length(next_random()), choice[27]);
      end
      cycle(ready, frame);
    end
  endtask

  virtual task body();
    int unsigned run_start = checks.run_edges;
    int unsigned finals_start = checks.final_count;
    int unsigned binds_start = checks.bind_count;
    generator = seed;
    for (int epoch = 0; epoch < 4; epoch++) begin
      int unsigned window_start;
      boot(random_policy(epoch));
      window_start = checks.run_edges;
      random_edges(epoch);
      require(checks.run_edges - window_start == 512, "512 sampled RUN-active stimulus edges");
      drain();
      control(STOP);
    end
    require(checks.run_edges - run_start >= 2048, "seed RUN-active sampled-edge budget");
    require(checks.final_count - finals_start > 0 &&
            checks.final_count - finals_start == checks.bind_count - binds_start,
            "seed bound/final reconciliation");
    $display("SEED_PASS seed=%0d profile=%0d stimulus_run_edges=2048 total_run_edges=%0d drained_frames=%0d",
             seed, profile, checks.run_edges - run_start, checks.final_count - finals_start);
  endtask
endclass
