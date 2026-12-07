// The state transition uses the caller request and the model's old state only.
class scheduler_model;
  typedef record_t fifo_t[$];
  fifo_t fifo[QUEUES];
  config_t policy;
  state_t state;
  bit [DESCRIPTORS-1:0] live;
  bit [LANES-1:0] held_offer;
  int profile;
  int lanes;
  int reset_edges;
  decisions_t decision;

  function new(int profile);
    this.profile = profile;
    lanes = egress_count(profile);
    clear();
  endfunction

  function void clear();
    foreach (fifo[qid]) fifo[qid].delete();
    live = '0;
    held_offer = '0;
    state = '0;
    policy = default_policy(profile);
  endfunction

  function bit empty();
    return live == '0 && state.active == '0 &&
           state.current == '0 && state.successor == '0;
  endfunction

  function automatic bit valid_bucket(bucket_t setup);
    return int'(setup.rate) <= 8 * UNIT &&
           (!setup.enabled || (setup.rate > 0 && int'(setup.capacity) >= frame_max(profile)));
  endfunction

  function automatic longint unsigned demand(record_t frame);
    return longint'(frame.metadata.bytes) * UNIT;
  endfunction

  function automatic bit fits(bucket_t setup, bit [31:0] balance, record_t frame);
    return !setup.enabled || longint'(balance) >= demand(frame);
  endfunction

  function automatic bit [31:0] refill(bucket_t setup, bit [31:0] balance,
                                       record_t binding);
    longint unsigned next_balance;
    longint unsigned capacity = longint'(setup.capacity) * UNIT;
    if (!setup.enabled) return 0;
    next_balance = longint'(balance) + longint'(setup.rate);
    if (binding.present) next_balance -= demand(binding);
    return 32'(next_balance > capacity ? capacity : next_balance);
  endfunction

  function automatic bit legal_publication(record_t frame);
    return int'(frame.qid) < CLASSES * lanes && int'(frame.metadata.ingress) < lanes &&
           int'(frame.descriptor) < descriptor_count(profile) && !live[frame.descriptor] &&
           frame.metadata.bytes inside {[60:frame_max(profile)]} &&
           int'(frame.metadata.first_cell) < cell_count(profile) &&
           int'(frame.metadata.cells) == (int'(frame.metadata.bytes) + 63) / 64 &&
           (!frame.metadata.mark || frame.metadata.ecn inside {2, 1});
  endfunction

  function automatic string check_request(request_t request);
    if (request.publication.present && (!state.run || !legal_publication(request.publication)))
      return "PUBLICATION_CALLER";
    if (request.control != HOLD && (request.publication.present || request.offer != 0))
      return "CONTROL_CALLER";
    if ((request.offer >> lanes) != 0 || (request.ready >> lanes) != 0)
      return "CALLER_LANE";
    for (int lane = 0; lane < lanes; lane++) begin
      if (request.offer[lane] && (!state.run || !state.current[lane].record.present))
        return "TX_CALLER";
      if (held_offer[lane] && !request.offer[lane] && request.control != LOCAL_RESET)
        return "TX_HOLD_CALLER";
    end
    return "";
  endfunction

  // Return the head selected from the pre-edge FIFO view. The eventual append
  // participates only in the queue's merged emptiness decision.
  function automatic record_t choose(int lane, record_t publication);
    int selected = -1;
    int base_qid = lane * CLASSES;
    int starting_class = int'(state.cursor[lane]);
    int high_class = int'(policy.high_class[lane]);
    bit [CLASSES-1:0] eligible = '0;
    bit merged_nonempty;
    int credit;
    record_t old_head;

    for (int c = 0; c < CLASSES; c++) begin
      int qid = base_qid + c;
      if (fifo[qid].size() != 0)
        eligible[c] = fits(policy.queue_bucket[qid], state.queue_balance[qid], fifo[qid][0]) &&
                      fits(policy.port_bucket[lane], state.port_balance[lane], fifo[qid][0]);
    end
    decision.eligible[lane] = eligible;
    decision.opportunity[lane] = !state.successor[lane].present &&
                                state.current[lane].remaining <= 16;
    if (!decision.opportunity[lane]) return '0;
    if (policy.mode[lane] == STRICT_DRR && eligible[high_class])
      return fifo[base_qid + high_class][0];
    if (policy.mode[lane] != RR && state.retained[lane] && !eligible[starting_class]) begin
      decision.parked[lane] = 1;
      starting_class = (starting_class + 1) % CLASSES;
      state.cursor[lane] = 2'(starting_class);
      state.retained[lane] = 0;
    end
    for (int offset = 0; offset < CLASSES; offset++) begin
      int c = (starting_class + offset) % CLASSES;
      if (eligible[c] && !(policy.mode[lane] == STRICT_DRR && c == high_class)) begin
        selected = base_qid + c;
        break;
      end
    end
    if (selected < 0) return '0;

    old_head = fifo[selected][0];
    if (policy.mode[lane] == RR) begin
      state.cursor[lane] = 2'(selected + 1);
      return old_head;
    end

    credit = int'(state.deficit[selected]);
    if (!state.visit_open[selected]) credit += int'(policy.quantum[selected]);
    decision.visited_qid[lane] = 4'(selected);
    decision.visit_credit[lane] = 13'(credit);
    if (credit > 4096 + frame_max(profile) - 1)
      decision.credit_overflow[lane] = 1;
    if (credit < int'(old_head.metadata.bytes)) begin
      if (state.retained[lane]) decision.visit[lane] = KEEP_MISS;
      else if (state.visit_open[selected]) decision.visit[lane] = RESUME_MISS;
      else decision.visit[lane] = NEW_MISS;
      state.deficit[selected] = 13'(credit);
      state.visit_open[selected] = 0;
      state.retained[lane] = 0;
      state.cursor[lane] = 2'(selected + 1);
      return '0;
    end

    if (state.retained[lane]) decision.visit[lane] = KEEP_BIND;
    else if (state.visit_open[selected]) decision.visit[lane] = RESUME_BIND;
    else decision.visit[lane] = NEW_BIND;
    merged_nonempty = fifo[selected].size() > 1 ||
                      (publication.present && publication.qid == 4'(selected));
    state.visit_open[selected] = merged_nonempty;
    state.retained[lane] = merged_nonempty;
    if (merged_nonempty) begin
      state.deficit[selected] = 13'(credit - int'(old_head.metadata.bytes));
      state.cursor[lane] = 2'(selected);
    end else begin
      state.deficit[selected] = 0;
      state.cursor[lane] = 2'(selected + 1);
    end
    return old_head;
  endfunction

  function automatic void advance_tx(int lane, request_t request, ref sampled_t edge_data);
    slot_t active_slot = state.current[lane];
    record_t next_slot = state.successor[lane];
    record_t binding = edge_data.binding[lane];
    bit accepted = request.offer[lane] && request.ready[lane];

    held_offer[lane] = request.offer[lane] && !request.ready[lane];
    if (binding.present) begin
      if (!active_slot.record.present) begin
        state.current[lane] = '{binding, 8'(frame_beats(binding))};
        return;
      end
      next_slot = binding;
    end
    if (accepted) begin
      edge_data.accepted[lane] = '{1, active_slot.remaining == 1,
                                   active_slot.record.descriptor};
      active_slot.remaining--;
      if (active_slot.remaining == 0) begin
        live[active_slot.record.descriptor] = 0;
        active_slot = '0;
        if (next_slot.present) begin
          edge_data.promoted[lane] = next_slot;
          active_slot = '{next_slot, 8'(frame_beats(next_slot))};
          next_slot = '0;
        end
      end
    end
    state.current[lane] = active_slot;
    state.successor[lane] = next_slot;
  endfunction

  function automatic string step(request_t request, output sampled_t edge_data);
    string error_name = check_request(request);
    edge_data = '0;
    decision = '0;
    if (error_name != "") return error_name;
    case (request.control)
      LOCAL_RESET: begin
        clear();
        reset_edges++;
      end
      INIT: begin
        if (reset_edges < 2 || state.initialized) return "INIT_CALLER";
        state.initialized = 1;
        reset_edges = 0;
      end
      CONFIGURE: begin
        if (!state.initialized || state.run || !empty()) return "CONFIG_CALLER";
        for (int lane = 0; lane < lanes; lane++) begin
          if (!(request.policy.mode[lane] inside {RR, DRR, STRICT_DRR}) ||
              !valid_bucket(request.policy.port_bucket[lane])) return "CONFIG_PORT";
        end
        for (int qid = 0; qid < CLASSES * lanes; qid++) begin
          if (!(request.policy.quantum[qid] inside {[64:4096]}) ||
              !valid_bucket(request.policy.queue_bucket[qid])) return "CONFIG_QUEUE";
        end
        policy = request.policy;
      end
      START: begin
        if (!state.initialized || state.run || !empty()) return "START_CALLER";
        state.run = 1;
        for (int lane = 0; lane < lanes; lane++)
          state.port_balance[lane] = policy.port_bucket[lane].enabled ?
                                     {policy.port_bucket[lane].capacity, 16'b0} : 0;
        for (int qid = 0; qid < CLASSES * lanes; qid++)
          state.queue_balance[qid] = policy.queue_bucket[qid].enabled ?
                                     {policy.queue_bucket[qid].capacity, 16'b0} : 0;
      end
      STOP: begin
        if (!state.run || !empty()) return "STOP_CALLER";
        state.run = 0;
      end
      HOLD: if (state.run) begin
        for (int lane = 0; lane < lanes; lane++) begin
          record_t binding = choose(lane, request.publication);
          if (decision.credit_overflow[lane]) return "DEFICIT_BOUND";
          if (binding.present) begin
            record_t removed = fifo[binding.qid].pop_front();
            edge_data.popped[lane] = '{1, removed.qid, removed.descriptor};
            edge_data.binding[lane] = removed;
            edge_data.slot_write[lane] = removed;
          end
          advance_tx(lane, request, edge_data);
          state.port_balance[lane] = refill(policy.port_bucket[lane],
                                            state.port_balance[lane], binding);
          for (int c = 0; c < CLASSES; c++) begin
            int qid = CLASSES * lane + c;
            record_t charge = binding.present && binding.qid == 4'(qid) ? binding : '0;
            state.queue_balance[qid] = refill(policy.queue_bucket[qid],
                                              state.queue_balance[qid], charge);
          end
        end
        if (request.publication.present) begin
          edge_data.appended = request.publication;
          live[request.publication.descriptor] = 1;
          fifo[request.publication.qid].push_back(request.publication);
        end
      end
      default: return "CONTROL_ENCODING";
    endcase

    for (int qid = 0; qid < CLASSES * lanes; qid++) begin
      state.depth[qid] = 9'(fifo[qid].size());
      state.active[qid] = state.depth[qid] != 0;
      state.head[qid] = state.active[qid] ? fifo[qid][0] : '0;
      if (int'(state.deficit[qid]) > 4096 + frame_max(profile) - 1)
        return "DEFICIT_BOUND";
    end
    edge_data.settled = state;
    return "";
  endfunction
endclass
