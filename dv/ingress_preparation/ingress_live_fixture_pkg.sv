package ingress_live_fixture_pkg;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;

    typedef struct packed {
        int descriptor, position;
        bit final_cell;
        logic [511:0] payload;
    } buffered_word_t;

    class fixture_frame;
        int port, qid, cells, status_slot, bytes_in, words_out;
        ingress_metadata_t header;
        int addresses[$];
    endclass

    class fixture_port;
        ingress_t capture_fifo[$];
        buffered_word_t words[$];
        disposition_t dispositions[RX_DISPOSITION_DEPTH];
        int status_head, status_tail, status_count;
        bit draining, source_mid_frame;
        int assembling = -1;
        int cleaning = -1;
        int fill_bytes;
        logic [511:0] assembling_word;
        int retire_fifo[$];
    endclass

    // Caller-side allocator. The ingress fixture owns frame/order state.
    // The responder owns only free IDs and the resource-event ledger.
    class ingress_pool_responder;
        int cell_count, descriptor_count, next_address, next_descriptor;
        bit cell_busy[CELLS], descriptor_busy[DESCS];
        pool_t counts;

        function new(int cell_count, int descriptor_count);
            this.cell_count = cell_count;
            this.descriptor_count = descriptor_count;
            next_address = cell_count - 1;
            next_descriptor = descriptor_count - 1;
        endfunction

        function void initialize();
            counts.physical_free = cell_count;
            counts.unreserved = cell_count;
            counts.free_desc = descriptor_count;
        endfunction

        function void offer_old_ranks(int ports, output logic [PORTS-1:0] valid,
                                      output logic [PORTS-1:0][7:0] ids);
            int rank;
            valid = '0;
            ids = '0;
            for (int offset = 0; offset < descriptor_count && rank < ports; offset++) begin
                int id;
                id = (next_descriptor + descriptor_count - offset) % descriptor_count;
                if (!descriptor_busy[id]) begin
                    valid[rank] = 1;
                    ids[rank] = 8'(id);
                    rank++;
                end
            end
        endfunction

        function void reserve(int descriptor, int qid, int demand);
            if (descriptor_busy[descriptor] || counts.unreserved < demand || counts.free_desc == 0)
                $fatal(1, "Caller reservation reused a live descriptor or exceeded credit");
            descriptor_busy[descriptor] = 1;
            next_descriptor = (descriptor + descriptor_count - 1) % descriptor_count;
            counts.free_desc--;
            counts.unreserved -= demand;
            counts.reserved_free += demand;
            counts.held[qid] += 11'(demand);
        endfunction

        function int old_write_address();
            if (counts.physical_free == 0 || counts.reserved_free == 0)
                return -1;
            for (int offset = 0; offset < cell_count; offset++) begin
                int address;
                address = (next_address + cell_count - offset) % cell_count;
                if (!cell_busy[address])
                    return address;
            end
            $fatal(1, "Free physical count disagrees with the caller bitmap");
            return -1;
        endfunction

        function int allocate_write();
            int addr;
            addr = old_write_address();
            if (addr < 0)
                $fatal(1, "Caller write has no old physical or reserved space");
            next_address = (addr + cell_count - 1) % cell_count;
            cell_busy[addr] = 1;
            counts.physical_free--;
            counts.reserved_free--;
            return addr;
        endfunction

        function void release_cell(int addr, int qid, bit is_abort);
            if (!cell_busy[addr])
                $fatal(1, "Caller returned a free cell");
            cell_busy[addr] = 0;
            counts.physical_free++;
            if (is_abort)
                counts.reserved_free++;
            else begin
                counts.unreserved++;
                counts.held[qid]--;
            end
        endfunction

        function void finish_descriptor(int descriptor, int qid, int abort_credits);
            if (!descriptor_busy[descriptor])
                $fatal(1, "Caller returned a free descriptor");
            descriptor_busy[descriptor] = 0;
            counts.free_desc++;
            counts.unreserved += abort_credits;
            counts.reserved_free -= abort_credits;
            counts.held[qid] -= 11'(abort_credits);
        endfunction
    endclass

    // Executable contract fixture for the signal-level caller. Its counters,
    // frame handles, disposition ring and address allocator are private to
    // this producer. The scoreboard sees only the sampled interface.
    class ingress_live_fixture;
        int ports, cells, descriptors, max_frame;
        fixture_port stream[PORTS];
        fixture_frame frames[DESCS];
        ingress_pool_responder pool;
        bit initialized, running, cancel_prefix;
        bit allow_full_capture_exchange = 1;
        bit allow_full_stage_exchange;
        int admit_start, write_start, cleanup_start, publish_next;
        longint unsigned sample_number;
        // Directed fixture control. The disabled sentinel leaves the
        // continuously generated component traffic unchanged.
        longint unsigned defer_cleanup_edge = '1;

        function new(int profile);
            ports = profile == SMALL ? 2 : 4;
            cells = profile == SMALL ? 16 : 1024;
            descriptors = profile == SMALL ? 8 : 256;
            max_frame = profile == SMALL ? 192 : 1536;
            reset_state();
        endfunction

        function void reset_state();
            foreach (stream[p])
                stream[p] = new;
            foreach (frames[d])
                frames[d] = null;
            pool = new(cells, descriptors);
            initialized = 0;
            running = 0;
            admit_start = 0;
            write_start = 0;
            cleanup_start = 0;
            publish_next = -1;
        endfunction

        function state_t port_state();
            state_t result;
            result = '0;
            result.pool = pool.counts;
            result.initialized = initialized;
            result.running = running;
            result.admit_cursor = admit_start;
            result.write_cursor = write_start;
            result.cleanup_cursor = cleanup_start;
            result.publication_pending = publish_next != -1;
            for (int p = 0; p < ports; p++) begin
                result.capture_depth[p] = 2'(stream[p].capture_fifo.size());
                result.stage_depth[p] = 3'(stream[p].words.size() + int'(stream[p].fill_bytes != 0));
                result.status_depth[p] = 4'(stream[p].status_count);
                result.status_head[p] = 3'(stream[p].status_head);
                result.status_tail[p] = 3'(stream[p].status_tail);
                result.assembling[p] = stream[p].assembling != -1;
                result.draining[p] = stream[p].draining;
                result.cleanup_pending[p] = stream[p].cleaning != -1;
            end
            return result;
        endfunction

        function bit idle();
            if (publish_next != -1 || pool.counts.physical_free != cells ||
                pool.counts.unreserved != cells || pool.counts.free_desc != descriptors)
                return 0;
            for (int p = 0; p < ports; p++)
                if (stream[p].capture_fifo.size() != 0 || stream[p].status_count != 0 ||
                    stream[p].draining || stream[p].source_mid_frame ||
                    stream[p].assembling != -1 || stream[p].cleaning != -1 ||
                    stream[p].words.size() != 0 || stream[p].retire_fifo.size() != 0)
                    return 0;
            return 1;
        endfunction

        function bit fits(int qid, int demand, policy_t policy, bit empty_pool);
            int owned, before_excess, after_excess, shared, outstanding;
            owned = empty_pool ? 0 : int'(pool.counts.held[qid]);
            if (!policy.dynamic_policy)
                return owned + demand <= int'(policy.limit[qid]);
            before_excess = owned > int'(policy.minimum[qid]) ? owned - int'(policy.minimum[qid]) : 0;
            after_excess = owned + demand - int'(policy.minimum[qid]);
            if (after_excess <= before_excess)
                return 1;
            // Remove protected budget and outstanding shared allocations from
            // the configured capacity. Compare before dividing or rounding.
            shared = cells;
            for (int q = 0; q < ports * CLASS_COUNT; q++) begin
                shared -= int'(policy.minimum[q]);
                outstanding = empty_pool ? 0 : int'(pool.counts.held[q]) - int'(policy.minimum[q]);
                if (outstanding > 0)
                    shared -= outstanding;
            end
            shared -= after_excess - before_excess;
            return shared >= 0 && 256 * after_excess <= int'(policy.alpha[qid]) * shared;
        endfunction

        function decision_t classify(ingress_metadata_t header, policy_t policy, int port);
            decision_t result;
            result = '0;
            result.present = 1;
            result.ingress_port = port;
            result.header = header;
            result.result = 1;
            result.route_valid = int'(header.destination) < ports && int'(header.traffic_class) < CLASS_COUNT;
            if (!result.route_valid) begin
                result.reason = BAD_ROUTE;
                return result;
            end
            result.qid = CLASS_COUNT * int'(header.destination) + int'(header.traffic_class);
            if (int'(header.length) < 60 || int'(header.length) > max_frame) begin
                result.reason = BAD_LENGTH;
                return result;
            end
            result.demand = 1 + (int'(header.length) - 1) / 64;
            if (!fits(result.qid, result.demand, policy, 1))
                result.reason = QUEUE_LIMIT;
            else if (pool.counts.free_desc == 0)
                result.reason = NO_DESCRIPTOR;
            else if (pool.counts.unreserved < result.demand)
                result.reason = NO_CELLS;
            else if (!fits(result.qid, result.demand, policy, 0))
                result.reason = QUEUE_LIMIT;
            else
                result.result = 0;
            return result;
        endfunction

        function int beat_bytes(int left);
            return left < 8 ? left : 8;
        endfunction

        function bit corrupt_beat(stream_beat_t beat, int left);
            logic [7:0] mask;
            mask = '0;
            for (int b = 0; b < beat_bytes(left); b++)
                mask[b] = 1;
            return beat.keep != mask || beat.last != (left <= 8);
        endfunction

        function void install(ref edge_t wire_values, input decision_t decision,
                              input int rank, input int ordinal);
            fixture_frame frame;
            int d, p;
            d = int'(wire_values.rank_id[rank]);
            p = decision.ingress_port;
            frame = new;
            frame.port = p;
            frame.qid = decision.qid;
            frame.cells = decision.demand;
            frame.header = decision.header;
            frame.status_slot = stream[p].status_tail;
            frames[d] = frame;
            stream[p].assembling = d;
            pool.reserve(d, int'(decision.qid), int'(decision.demand));
            wire_values.reserve[ordinal] = '{1, decision.qid, decision.demand, d};
            wire_values.installed_owner[p] = wire_values.reserve[ordinal];
        endfunction

        function void pop_status(ref edge_t wire_values, input int p);
            int slot;
            slot = stream[p].status_head;
            if (stream[p].status_count != 0 && stream[p].dispositions[slot].valid) begin
                wire_values.status_pop[p] = 1;
                wire_values.pulse[p] = stream[p].dispositions[slot];
                stream[p].status_head = (slot + 1) % RX_DISPOSITION_DEPTH;
                stream[p].status_count--;
            end
        endfunction

        function void complete_status(ref edge_t wire_values, input fixture_frame frame,
                                      input disposition_code_t status);
            stream[frame.port].dispositions[frame.status_slot].valid = 1;
            stream[frame.port].dispositions[frame.status_slot].code = status;
            wire_values.status_ready_write[frame.port][frame.status_slot] = 1;
        endfunction

        function void service(ref edge_t wire_values, ref int aborting[PORTS], input int writer);
            fixture_port lane;
            ingress_t head;
            decision_t decision;
            int origin, ordinal, rank;
            origin = admit_start;
            for (int offset = 0; offset < ports; offset++) begin
                int p, d, left;
                bit discard, error, full_without_exchange;
                p = (origin + offset) % ports;
                lane = stream[p];
                if (lane.capture_fifo.size() == 0)
                    continue;
                head = lane.capture_fifo[0];
                full_without_exchange = int'(wire_values.old.stage_depth[p]) == RX_STAGING_CELLS &&
                                        !(allow_full_stage_exchange && writer == p);
                discard = lane.draining;
                error = 0;
                d = lane.assembling;
                if (!discard) begin
                    if (d == -1) begin
                        if (lane.cleaning != -1 || lane.status_count == RX_DISPOSITION_DEPTH)
                            continue;
                        decision = classify(head.metadata, wire_values.policy, p);
                        discard = decision.result != 0;
                        error = !discard && corrupt_beat(head.beat, int'(head.metadata.length));
                        if (!discard && !error && full_without_exchange)
                            continue;
                        wire_values.decision[ordinal] = decision;
                        if (ordinal == 0)
                            admit_start = (p + 1) % ports;
                        if (!discard) begin
                            install(wire_values, decision, rank, ordinal);
                            rank++;
                            d = lane.assembling;
                        end
                        lane.dispositions[lane.status_tail] = '{
                            discard, decision.reason, head.metadata.length, head.metadata.destination,
                            head.metadata.traffic_class, head.metadata.tag_value
                        };
                        lane.status_tail = (lane.status_tail + 1) % RX_DISPOSITION_DEPTH;
                        lane.status_count++;
                        wire_values.status_insert[p] = 1;
                        wire_values.first[p] = 1;
                        ordinal++;
                    end else begin
                        left = int'(frames[d].header.length) - frames[d].bytes_in;
                        error = corrupt_beat(head.beat, left);
                        if (!error && lane.fill_bytes == 0 && full_without_exchange)
                            continue;
                    end
                end
                wire_values.pop[p] = 1;
                wire_values.popped[p] = lane.capture_fifo.pop_front();
                wire_values.discard[p] = discard || error;
                if (wire_values.discard[p]) begin
                    lane.draining = !head.beat.last;
                    if (error)
                        aborting[p] = d;
                end else
                    pack_bytes(wire_values, p, d, head.beat);
            end
        endfunction

        function void pack_bytes(ref edge_t wire_values, input int p, input int d,
                                 input stream_beat_t beat);
            fixture_port lane;
            fixture_frame frame;
            buffered_word_t word;
            lane = stream[p];
            frame = frames[d];
            word.descriptor = d;
            word.position = frame.bytes_in / 64;
            for (int b = 0; b < 8; b++) begin
                if (beat.keep[b]) begin
                    lane.assembling_word[lane.fill_bytes*8 +: 8] = beat.data[b*8 +: 8];
                    lane.fill_bytes++;
                    frame.bytes_in++;
                end
            end
            wire_values.assembly_write[p] = 1;
            if (beat.last || lane.fill_bytes == 64) begin
                word.payload = lane.assembling_word;
                word.final_cell = beat.last;
                lane.words.push_back(word);
                lane.fill_bytes = 0;
                lane.assembling_word = '0;
                wire_values.assembly_close[p] = 1;
            end
            if (beat.last)
                lane.assembling = -1;
        endfunction

        function int rotate_pick(bit writer);
            int start;
            start = writer ? write_start : cleanup_start;
            for (int i = 0; i < ports; i++) begin
                int p;
                p = (start + i) % ports;
                if (writer ? stream[p].words.size() != 0 : stream[p].cleaning != -1)
                    return p;
            end
            return -1;
        endfunction

        function publication_t packet_info(int d);
            fixture_frame frame;
            frame = frames[d];
            return '{1, frame.port, d, frame.qid, frame.addresses[0], frame.cells,
                     frame.header.length, frame.header.tag_value, frame.header.original_ecn, 0};
        endfunction

        function void publish_old(ref edge_t wire_values);
            fixture_frame old_packet;
            if (publish_next == -1)
                return;
            old_packet = frames[publish_next];
            wire_values.publication = packet_info(publish_next);
            wire_values.publication.mark = wire_values.policy.ecn_enable[old_packet.qid] &&
                wire_values.old.pool.held[old_packet.qid] >= wire_values.policy.threshold[old_packet.qid] &&
                (old_packet.header.original_ecn == 1 || old_packet.header.original_ecn == 2);
            wire_values.queue_append = wire_values.publication;
            stream[old_packet.qid / CLASS_COUNT].retire_fifo.push_back(publish_next);
            complete_status(wire_values, old_packet, COMMITTED);
            publish_next = -1;
        endfunction

        function void write_cell(ref edge_t wire_values, input int port, input int aborting[PORTS]);
            int address, last_addr, d;
            buffered_word_t word;
            fixture_frame frame;
            if (port == -1)
                return;
            word = stream[port].words.pop_front();
            d = word.descriptor;
            frame = frames[d];
            write_start = (port + 1) % ports;
            if (cancel_prefix && aborting[port] == d) begin
                wire_values.write_grant = '{1, port, d, word.position, word.final_cell, 1};
                return;
            end
            address = pool.allocate_write();
            wire_values.write_grant = '{1, port, d, word.position, word.final_cell, 0};
            wire_values.write_offer = 1;
            wire_values.write_accept = 1;
            wire_values.write_id = address;
            wire_values.staged_remove = 1;
            wire_values.committed_write = '{1, address, word.payload};
            wire_values.ram_write = wire_values.committed_write;
            if (frame.addresses.size() != 0) begin
                last_addr = frame.addresses[frame.addresses.size() - 1];
                wire_values.committed_append = '{1, last_addr, address};
                wire_values.link_append = wire_values.committed_append;
            end
            frame.addresses.push_back(address);
            frame.words_out++;
            if (word.final_cell) begin
                publish_next = d;
                wire_values.final_record = packet_info(d);
            end
        endfunction

        function void cleanup_old(ref edge_t wire_values, input int p);
            fixture_frame frame;
            int d, address;
            bit has_cell, done;
            if (p == -1)
                return;
            d = stream[p].cleaning;
            frame = frames[d];
            wire_values.cleanup_grant = 1;
            wire_values.cleanup_ingress = p;
            cleanup_start = (p + 1) % ports;
            has_cell = frame.addresses.size() != 0;
            address = 0;
            if (has_cell) begin
                address = frame.addresses.pop_front();
                pool.release_cell(address, frame.qid, 1);
                if (frame.addresses.size() != 0)
                    wire_values.cleanup_lookup = '{1, address, frame.addresses[0]};
            end
            done = frame.addresses.size() == 0 && wire_values.pre_edge != defer_cleanup_edge;
            wire_values.cleanup = '{has_cell || done, has_cell, done, address, d,
                                    frame.qid, done ? frame.cells : 0};
            wire_values.pool_return[ports] = wire_values.cleanup;
            if (done) begin
                complete_status(wire_values, frame, FRAME_ERROR);
                pool.finish_descriptor(d, frame.qid, frame.cells);
                frames[d] = null;
                stream[p].cleaning = -1;
            end
        endfunction

        function void record_abort(ref edge_t wire_values, input int p, input int d);
            fixture_frame frame;
            if (d == -1)
                return;
            frame = frames[d];
            wire_values.abort_mark[p] = '{1, d, frame.qid, frame.cells, frame.addresses.size(),
                                         frame.addresses.size() == 0 ? 0 : frame.addresses[0]};
            wire_values.invalidate[p] = 1;
            stream[p].cleaning = d;
            stream[p].assembling = -1;
            stream[p].fill_bytes = 0;
            stream[p].assembling_word = '0;
            for (int i = stream[p].words.size() - 1; i >= 0; i--)
                if (stream[p].words[i].descriptor == d)
                    stream[p].words.delete(i);
        endfunction

        function void retire(ref edge_t wire_values, input int p, input int d);
            fixture_frame frame;
            int address, removed;
            bit done;
            if (d == -1)
                return;
            frame = frames[d];
            address = frame.addresses.pop_front();
            done = frame.addresses.size() == 0;
            pool.release_cell(address, frame.qid, 0);
            wire_values.pool_return[p] = '{1, 1, done, address, d, frame.qid, 0};
            if (done) begin
                removed = stream[p].retire_fifo.pop_front();
                pool.finish_descriptor(d, frame.qid, 0);
                frames[d] = null;
            end
        endfunction

        function edge_t advance(bit rst_n, bit reset_assertion, bit desired_run, policy_t policy,
                                ingress_t [PORTS-1:0] offered, bit [PORTS-1:0] tx_step);
            edge_t wire_values;
            int writer, cleaner;
            int aborting[PORTS], retiring[PORTS];
            wire_values = '0;
            wire_values.pre_edge = sample_number++;
            wire_values.settled_edge = wire_values.pre_edge;
            wire_values.rst_n = rst_n;
            wire_values.reset_assertion = reset_assertion;
            wire_values.run_enable = desired_run;
            wire_values.policy = policy;
            wire_values.offered = offered;
            wire_values.old = port_state();
            if (!rst_n)
                reset_state();
            else if (!initialized) begin
                initialized = 1;
                pool.initialize();
            end else if (running) begin
                writer = rotate_pick(1);
                cleaner = rotate_pick(0);
                pool.offer_old_ranks(ports, wire_values.rank_valid, wire_values.rank_id);
                for (int p = 0; p < ports; p++) begin
                    aborting[p] = -1;
                    retiring[p] = tx_step[p] && stream[p].retire_fifo.size() != 0 ?
                        stream[p].retire_fifo[0] : -1;
                    pop_status(wire_values, p);
                end
                publish_old(wire_values);
                service(wire_values, aborting, writer);
                write_cell(wire_values, writer, aborting);
                cleanup_old(wire_values, cleaner);
                for (int p = 0; p < ports; p++) begin
                    wire_values.ready[p] = int'(wire_values.old.capture_depth[p]) < RX_CAPTURE_DEPTH ||
                                          (allow_full_capture_exchange && wire_values.pop[p]);
                    if (wire_values.ready[p] && offered[p].valid) begin
                        wire_values.capture[p] = 1;
                        stream[p].capture_fifo.push_back(offered[p]);
                        stream[p].source_mid_frame = !offered[p].beat.last;
                    end
                    record_abort(wire_values, p, aborting[p]);
                    retire(wire_values, p, retiring[p]);
                end
                running = desired_run;
            end else
                running = desired_run;
            wire_values.settled = port_state();
            return wire_values;
        endfunction
    endclass
endpackage
