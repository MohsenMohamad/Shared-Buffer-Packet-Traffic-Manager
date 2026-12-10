class scheduler_model;
    queue_publication_t pending[N_Q][$];
    queue_binding_t live[N_TX][$];
    int unaccepted[N_TX], rotation[N_TX], role[N_TX];
    int credit[N_Q];
    typedef enum {CLOSED, CURRENT, PARKED} visit_t;
    visit_t visits[N_Q];
    longint unsigned queue_tokens[N_Q], port_tokens[N_TX];
    bit running;

    int inspected[N_TX], offered_credit[N_TX];
    bit [N_Q-1:0] queue_fits, port_fits, visit_resumed;
    bit [N_TX-1:0] lower_waiting, eligible_work, parked_now;

    function void reset();
        foreach (pending[q])
            pending[q].delete();
        foreach (live[e])
            live[e].delete();
        unaccepted = '{default: 0};
        rotation = '{default: 0};
        role = '{default: 0};
        credit = '{default: 0};
        visits = '{default: CLOSED};
        queue_tokens = '{default: 0};
        port_tokens = '{default: 0};
        running = 0;
    endfunction

    function bit empty();
        foreach (pending[q])
            if (pending[q].size() != 0)
                return 0;
        foreach (live[e])
            if (live[e].size() != 0)
                return 0;
        return 1;
    endfunction

    function state_t snapshot();
        state_t state = '0;
        state.running = running;
        foreach (pending[q]) begin
            state.depth[q] = desc_count_t'(pending[q].size());
            state.active[q] = pending[q].size() != 0;
            if (state.active[q])
                state.heads[q] = '{1'b1, pending[q][0].desc, pending[q][0].metadata};
            state.deficit[q] = deficit_t'(credit[q]);
            state.visit_open[q] = visits[q] != CLOSED;
            state.queue_balance[q] = balance_t'(queue_tokens[q]);
        end
        foreach (live[e]) begin
            state.cursor[e] = class_id_t'(rotation[e]);
            state.current_valid[e] = visits[e*N_CLASS + rotation[e]] == CURRENT;
            state.active_index[e] = slot_index_t'(role[e]);
            state.port_balance[e] = balance_t'(port_tokens[e]);
            state.remaining[e] = beat_count_t'(unaccepted[e]);
            if (live[e].size() != 0) begin
                state.active_owner[e] = live[e][0];
                state.slots[e][role[e]] = live[e][0];
            end
            if (live[e].size() == 2) begin
                state.next_owner[e] = live[e][1];
                state.slots[e][1-role[e]] = live[e][1];
            end
        end
        return state;
    endfunction

    function bit can_bind(int e);
        return running && (live[e].size() == 0 || (live[e].size() == 1 && unaccepted[e] <= 16));
    endfunction

    function void check_fresh(queue_publication_t item);
        foreach (pending[q])
            foreach (pending[q][index])
                if (item.desc == pending[q][index].desc)
                    `uvm_fatal("MODEL_REUSE", "A queue already owns the appended descriptor")
        foreach (live[e])
            foreach (live[e][index])
                if (item.desc == live[e][index].desc)
                    `uvm_fatal("MODEL_REUSE", "A frame slot already owns the appended descriptor")
    endfunction

    function void evaluate_tokens(drive_t pins, int e);
        foreach (pending[q]) begin
            if (q / N_CLASS != e || pending[q].size() == 0)
                continue;
            queue_fits[q] = !pins.queue_config[q].bucket.enabled ||
                queue_tokens[q] >= (64'(pending[q][0].metadata.length) << 16);
            port_fits[q] = !pins.port_config[e].bucket.enabled ||
                port_tokens[e] >= (64'(pending[q][0].metadata.length) << 16);
        end
    endfunction

    function int select_queue(drive_t pins, int e);
        int base = e*N_CLASS;
        int high = base + int'(pins.port_config[e].strict_class);
        schedule_mode_t mode = pins.port_config[e].mode;
        logic [N_Q-1:0] eligible = queue_fits & port_fits;
        int current = base + rotation[e];
        int selected = -1;

        if (mode == STRICT_DRR) begin
            for (int q = base; q < base + N_CLASS; q++)
                if (q != high && eligible[q])
                    lower_waiting[e] = 1;
            if (eligible[high]) begin
                eligible_work[e] = 1;
                return high;
            end
        end
        if (mode != PACKET_RR && visits[current] == CURRENT && !eligible[current]) begin
            visits[current] = PARKED;
            parked_now[e] = 1;
        end
        for (int i = 0; i < N_CLASS; i++) begin
            int q = base + (rotation[e] + i) % N_CLASS;
            if (mode == STRICT_DRR && q == high)
                continue;
            if (eligible[q]) begin
                selected = q;
                break;
            end
        end
        if (selected == -1) begin
            if (parked_now[e])
                rotation[e] = (rotation[e] + 1) % N_CLASS;
            return -1;
        end
        eligible_work[e] = 1;
        if (mode == PACKET_RR) begin
            rotation[e] = (selected + 1) % N_CLASS;
            return selected;
        end

        inspected[e] = selected;
        visit_resumed[selected] = visits[selected] == PARKED;
        if (visits[selected] == CLOSED)
            credit[selected] += int'(pins.queue_config[selected].quantum);
        offered_credit[e] = credit[selected];
        if (credit[selected] < int'(pending[selected][0].metadata.length)) begin
            visits[selected] = CLOSED;
            rotation[e] = (selected + 1) % N_CLASS;
            return -1;
        end
        credit[selected] -= int'(pending[selected][0].metadata.length);
        visits[selected] = CURRENT;
        rotation[e] = selected % N_CLASS;
        return selected;
    endfunction

    function longint unsigned refill(bucket_config_t cfg, longint unsigned tokens,
                                      int cost, bit enabled_next);
        longint unsigned cap = 64'(cfg.capacity) << 16;
        longint unsigned result;
        if (!running && enabled_next)
            return cfg.enabled ? cap : 0;
        if (!running || !cfg.enabled)
            return tokens;
        result = tokens - (64'(cost) << 16) + 64'(cfg.rate);
        return result > cap ? cap : result;
    endfunction

    function void advance(drive_t pins, ref edge_t expected);
        int costs[N_Q] = '{default: 0};
        int port_cost[N_TX] = '{default: 0};
        inspected = '{default: -1};
        offered_credit = '{default: 0};
        queue_fits = '0;
        port_fits = '0;
        visit_resumed = '0;
        lower_waiting = '0;
        eligible_work = '0;
        parked_now = '0;

        if (!pins.rst_n)
            reset();
        expected.old_state = snapshot();
        if (running && pins.publication.present) begin
            check_fresh(pins.publication);
            expected.published = pins.publication;
        end

        foreach (live[e]) begin
            int q = -1;
            int old_size = live[e].size();
            bit retire = running && pins.accept[e].beat && pins.accept[e].frame_final;
            int destination = (old_size == 0 || retire) ? role[e] : 1-role[e];

            expected.window[e] = can_bind(e);
            for (int slot = 0; slot < FRAME_SLOTS; slot++)
                expected.controls[e][slot].destination = slot_index_t'(slot);
            evaluate_tokens(pins, e);
            if (expected.window[e])
                q = select_queue(pins, e);
            expected.new_park[e] = parked_now[e];
            if (running && pins.accept[e].beat)
                unaccepted[e]--;
            if (retire) begin
                void'(live[e].pop_front());
                expected.controls[e][role[e]].clear = 1;
                if (old_size == 2)
                    role[e] = 1-role[e];
                unaccepted[e] = live[e].size() == 0 ? 0 : (int'(live[e][0].metadata.length) + 7)/8;
            end

            if (q < 0)
                continue;
            expected.binding[e] = pending[q].pop_front();
            expected.dispatched[e] = '{1'b1, qid_t'(q), expected.binding[e].desc};
            expected.selection[e] = '{1'b1, class_id_t'(q % N_CLASS)};
            expected.capture[e][destination] = expected.binding[e];
            expected.controls[e][destination].write = 1;
            if (live[e].size() == 0)
                unaccepted[e] = (int'(expected.binding[e].metadata.length) + 7)/8;
            live[e].push_back(expected.binding[e]);
            costs[q] = int'(expected.binding[e].metadata.length);
            port_cost[e] = costs[q];

            if (pending[q].size() == 0 && !(expected.published.present && expected.published.qid == qid_t'(q))) begin
                credit[q] = 0;
                visits[q] = CLOSED;
                if (inspected[e] == q)
                    rotation[e] = (q + 1) % N_CLASS;
            end
        end
        if (expected.published.present)
            pending[expected.published.qid].push_back(expected.published);
        if (pins.rst_n) begin
            foreach (queue_tokens[q])
                queue_tokens[q] = refill(pins.queue_config[q].bucket, queue_tokens[q], costs[q], pins.run_enable);
            foreach (port_tokens[e])
                port_tokens[e] = refill(pins.port_config[e].bucket, port_tokens[e], port_cost[e], pins.run_enable);
            running = pins.run_enable;
        end
        expected.settled = snapshot();
    endfunction
endclass
