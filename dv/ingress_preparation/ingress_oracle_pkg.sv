package ingress_oracle_pkg;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_policy_pkg::*;

    typedef struct packed {
        longint unsigned epoch, sequence_id;
        int unsigned ingress_port;
    } identity_t;

    typedef struct packed {
        ingress_t record;
        identity_t identity;
    } capture_t;

    typedef struct packed {
        disposition_t record;
        identity_t identity;
        bit ready;
    } status_t;

    typedef struct packed {
        int unsigned descriptor, position, valid_bytes;
        logic [511:0] bytes;
        bit final_cell;
    } staged_t;

    class frame_state;
        identity_t identity;
        ingress_metadata_t header;
        int unsigned qid, demand, consumed, written, retired, status_slot;
        int unsigned chain[$];
        bit published, marked, deferred;
        longint unsigned mark_edge, last_cleanup, deadline;
    endclass

    class lane_state;
        capture_t captures[$];
        staged_t staged[$];
        status_t status[RX_DISPOSITION_DEPTH];
        int unsigned status_head, status_tail, status_count;
        longint unsigned next_sequence, capture_sequence;
        bit capture_continuation, draining, holding;
        ingress_t held_offer;
        int assembly = -1;
        int abort_owner = -1;
        int unsigned partial_bytes;
        logic [511:0] partial_data;

        function int unsigned stage_depth();
            return staged.size() + int'(partial_bytes != 0);
        endfunction
    endclass

    class ingress_oracle;
        int unsigned lanes, capacity, descriptor_count, max_length;
        int unsigned admit_cursor, write_cursor, cleanup_cursor;
        longint unsigned epoch, expected_edge;
        int unsigned reset_rises;
        int unsigned canceled_descriptors, canceled_cells, canceled_statuses, canceled_beats;
        bit initialized, running, resetting;
        int pending_publication = -1;
        lane_state lane[PORTS];
        frame_state owner[DESCS];
        int cell_owner[CELLS];
        policy_t previous_policy;
        string alarm;

        function new(int profile);
            lanes = profile == SMALL ? 2 : 4;
            capacity = profile == SMALL ? 16 : 1024;
            descriptor_count = profile == SMALL ? 8 : 256;
            max_length = profile == SMALL ? 192 : 1536;
            clear_epoch();
        endfunction

        function void clear_epoch();
            initialized = 0;
            running = 0;
            admit_cursor = 0;
            write_cursor = 0;
            cleanup_cursor = 0;
            pending_publication = -1;
            foreach (lane[p])
                lane[p] = new;
            foreach (owner[d])
                owner[d] = null;
            foreach (cell_owner[c])
                cell_owner[c] = -1;
            previous_policy = '0;
            for (int q = 0; q < lanes * CLASS_COUNT; q++) begin
                previous_policy.limit[q] = 11'(capacity);
                previous_policy.threshold[q] = 11'd1;
            end
        endfunction

        virtual function void check(bit condition, string detector);
            if (!condition && alarm == "")
                alarm = detector;
        endfunction

        function pool_t counts();
            pool_t calculated;
            int unsigned owned_cells, reserved_cells;
            calculated = '0;
            if (!initialized)
                return calculated;
            calculated.free_desc = descriptor_count;
            for (int d = 0; d < descriptor_count; d++) begin
                if (owner[d] != null) begin
                    calculated.free_desc--;
                    calculated.held[owner[d].qid] += 11'(owner[d].demand - owner[d].retired);
                    reserved_cells += owner[d].demand - owner[d].retired;
                end
            end
            for (int c = 0; c < capacity; c++)
                owned_cells += int'(cell_owner[c] >= 0);
            calculated.unreserved = capacity - reserved_cells;
            calculated.physical_free = capacity - owned_cells;
            calculated.reserved_free = reserved_cells - owned_cells;
            check(reserved_cells <= capacity && owned_cells <= reserved_cells,
                  "CONSERVATION");
            return calculated;
        endfunction

        function state_t snapshot();
            state_t state;
            state = '0;
            state.pool = counts();
            state.initialized = initialized;
            state.running = running;
            state.admit_cursor = admit_cursor;
            state.write_cursor = write_cursor;
            state.cleanup_cursor = cleanup_cursor;
            state.publication_pending = pending_publication >= 0;
            for (int p = 0; p < lanes; p++) begin
                state.capture_depth[p] = 2'(lane[p].captures.size());
                state.stage_depth[p] = 3'(lane[p].stage_depth());
                state.status_depth[p] = 4'(lane[p].status_count);
                state.status_head[p] = 3'(lane[p].status_head);
                state.status_tail[p] = 3'(lane[p].status_tail);
                state.assembling[p] = lane[p].assembly >= 0;
                state.draining[p] = lane[p].draining;
                state.cleanup_pending[p] = lane[p].abort_owner >= 0;
            end
            return state;
        endfunction

        function bit idle();
            if (pending_publication >= 0)
                return 0;
            for (int p = 0; p < lanes; p++)
                if (lane[p].captures.size() != 0 || lane[p].stage_depth() != 0 ||
                    lane[p].status_count != 0 || lane[p].assembly >= 0 ||
                    lane[p].draining || lane[p].abort_owner >= 0 ||
                    lane[p].capture_continuation)
                    return 0;
            foreach (owner[d])
                if (owner[d] != null)
                    return 0;
            foreach (cell_owner[c])
                if (cell_owner[c] >= 0)
                    return 0;
            return 1;
        endfunction

        function void check_policy(policy_t policy, bit was_idle);
            int unsigned protected_cells;
            for (int q = 0; q < lanes * CLASS_COUNT; q++) begin
                check(int'(policy.limit[q]) <= capacity && int'(policy.minimum[q]) <= capacity &&
                      int'(policy.alpha[q]) <= MAX_ALPHA && policy.threshold[q] >= 1 &&
                      int'(policy.threshold[q]) <= capacity, "CALLER_POLICY");
                protected_cells += int'(policy.minimum[q]);
            end
            check(protected_cells <= capacity, "CALLER_POLICY");
            check(policy == previous_policy || (was_idle && !running),
                  "CALLER_POLICY_CHANGE");
            previous_policy = policy;
        endfunction

        function bit same_status(disposition_t actual, disposition_t wanted);
            return actual.valid == wanted.valid && (!wanted.valid || actual == wanted);
        endfunction

        function bit quiescent(edge_t e);
            if (e.ready != '0 || e.capture != '0 || e.pop != '0 || e.write_grant.present ||
                e.write_offer || e.write_accept || e.staged_remove || e.ram_write.present ||
                e.committed_write.present || e.link_append.present || e.committed_append.present ||
                e.final_record.present || e.publication.present || e.queue_append.present ||
                e.cleanup_grant || e.cleanup.present || e.cleanup_lookup.present ||
                e.assembly_write != '0 || e.assembly_close != '0 || e.invalidate != '0 ||
                e.status_insert != '0 || e.status_pop != '0 || e.status_ready_write != '0)
                return 0;
            for (int p = 0; p < PORTS; p++)
                if (e.pulse[p].valid || e.abort_mark[p].present || e.reserve[p].present ||
                    e.installed_owner[p].present || e.decision[p].present)
                    return 0;
            for (int p = 0; p <= PORTS; p++)
                if (e.pool_return[p].present || e.pool_return[p].has_cell || e.pool_return[p].done)
                    return 0;
            return 1;
        endfunction

        function publication_t frame_record(frame_state frame);
            publication_t item;
            item = '0;
            item.present = 1;
            item.ingress_port = frame.identity.ingress_port;
            item.qid = frame.qid;
            item.first_cell = frame.chain[0];
            item.cells = frame.demand;
            item.length = frame.header.length;
            item.tag_value = frame.header.tag_value;
            item.original_ecn = frame.header.original_ecn;
            return item;
        endfunction

        function bit same_publication(publication_t actual, publication_t wanted);
            return actual.present == wanted.present && (!wanted.present || actual == wanted);
        endfunction

        function void complete_status(frame_state frame, disposition_code_t code,
                                      ref bit [PORTS-1:0][7:0] touched);
            int unsigned p, slot;
            p = frame.identity.ingress_port;
            slot = frame.status_slot;
            check(lane[p].status[slot].identity == frame.identity &&
                  !lane[p].status[slot].ready, "STATUS_IDENTITY");
            lane[p].status[slot].record.code = code;
            lane[p].status[slot].ready = 1;
            touched[p][slot] = 1;
        endfunction

        function int old_write_winner();
            for (int step = 0; step < lanes; step++) begin
                int p;
                p = (write_cursor + step) % lanes;
                if (lane[p].staged.size() != 0)
                    return p;
            end
            return -1;
        endfunction

        function int old_cleanup_winner();
            for (int step = 0; step < lanes; step++) begin
                int p;
                p = (cleanup_cursor + step) % lanes;
                if (lane[p].abort_owner >= 0)
                    return p;
            end
            return -1;
        endfunction

        function void validate_ranks(edge_t e, int unsigned old_free_desc);
            bit [DESCS-1:0] seen;
            for (int r = 0; r < PORTS; r++) begin
                check(e.rank_valid[r] == (r < lanes && r < old_free_desc), "RANK_VALID");
                if (e.rank_valid[r]) begin
                    int unsigned d;
                    d = int'(e.rank_id[r]);
                    check(d < descriptor_count && owner[d] == null && !seen[d], "RANK_FREE");
                    seen[d] = 1;
                end
            end
        endfunction

        function void verify_write(edge_t e, int winner, staged_t cell_word, int aborting);
            frame_state frame;
            bit eligible_abort, accepted;
            int unsigned addr;
            check(e.write_grant.present == (winner >= 0), "WRITE_GRANT");
            if (winner >= 0) begin
                check(e.write_grant.ingress_port == winner &&
                      e.write_grant.descriptor == cell_word.descriptor &&
                      e.write_grant.position == cell_word.position &&
                      e.write_grant.final_cell == cell_word.final_cell, "WRITE_GRANT");
                eligible_abort = aborting == int'(cell_word.descriptor);
                check(!e.write_grant.canceled || eligible_abort, "WRITE_CANCEL");
                accepted = !e.write_grant.canceled;
                write_cursor = (winner + 1) % lanes;
            end
            check(e.write_offer == accepted && e.write_accept == accepted &&
                  e.staged_remove == accepted, "WRITE_COMMIT");
            check(e.committed_write.present == accepted && e.ram_write.present == accepted,
                  "WRITE_PRESENCE");
            if (!accepted) begin
                check(!e.committed_append.present && !e.link_append.present &&
                      !e.final_record.present, "WRITE_PHANTOM");
                return;
            end
            addr = e.write_id;
            check(addr < capacity, "CELL_OLD_FREE");
            if (addr >= capacity)
                return;
            check(cell_owner[addr] < 0, "CELL_OLD_FREE");
            check(e.committed_write.address == addr && e.ram_write.address == addr, "WRITE_ADDRESS");
            for (int b = 0; b < cell_word.valid_bytes; b++)
                check(e.committed_write.data[b*8 +: 8] == cell_word.bytes[b*8 +: 8] &&
                      e.ram_write.data[b*8 +: 8] == cell_word.bytes[b*8 +: 8], "WRITE_BYTES");
            frame = owner[cell_word.descriptor];
            check(frame.written == cell_word.position && frame.written < frame.demand, "WRITE_POSITION");
            check(e.committed_append.present == (frame.chain.size() != 0) &&
                  e.link_append.present == (frame.chain.size() != 0), "LINK_PRESENCE");
            if (frame.chain.size() != 0) begin
                check(e.committed_append.predecessor == frame.chain[$] &&
                      e.link_append.predecessor == frame.chain[$] &&
                      e.committed_append.successor == addr &&
                      e.link_append.successor == addr, "LINK_APPEND");
            end
            cell_owner[addr] = int'(cell_word.descriptor);
            frame.chain.push_back(addr);
            frame.written++;
            if (cell_word.final_cell) begin
                publication_t completed;
                completed = frame_record(frame);
                completed.descriptor = cell_word.descriptor;
                check(frame.written == frame.demand &&
                      same_publication(e.final_record, completed), "FINAL_RECORD");
                pending_publication = int'(cell_word.descriptor);
            end else
                check(!e.final_record.present, "FINAL_RECORD");
        endfunction

        function int earliest_cleanup(int p, int marked_now, policy_t policy);
            int next_beat, remaining;
            bit discard_until_last, assembling;
            capture_t candidate;
            pool_t best_case_pool;
            verdict_t header;
            if (lane[p].abort_owner >= 0 || marked_now >= 0)
                return 1;
            next_beat = 0;
            discard_until_last = lane[p].draining;
            assembling = lane[p].assembly >= 0;
            if (assembling)
                remaining = int'(owner[lane[p].assembly].header.length) -
                            int'(owner[lane[p].assembly].consumed);
            best_case_pool = '0;
            best_case_pool.unreserved = capacity;
            best_case_pool.free_desc = descriptor_count;
            for (int offset = 1; offset < lanes; offset++) begin
                if (next_beat >= lane[p].captures.size()) begin
                    // New offers take one capture edge, then one service
                    // edge before the mark becomes visible to arbitration.
                    if (offset >= 2) begin
                        if (!discard_until_last)
                            return offset + 1;
                        discard_until_last = 0;
                    end
                    continue;
                end
                candidate = lane[p].captures[next_beat++];
                if (discard_until_last) begin
                    discard_until_last = !candidate.record.beat.last;
                    continue;
                end
                if (!assembling) begin
                    header = ingress_policy::evaluate(candidate.record.metadata, policy, best_case_pool,
                                                      lanes, capacity, max_length);
                    if (!header.granted) begin
                        discard_until_last = !candidate.record.beat.last;
                        continue;
                    end
                    remaining = int'(candidate.record.metadata.length);
                end
                if (!ingress_policy::well_framed(candidate.record.beat, 0, remaining))
                    return offset + 1;
                assembling = !candidate.record.beat.last;
                remaining -= 8;
            end
            return int'(lanes) + 1;
        endfunction

        function int latest_cleanup_gap(int winner, policy_t policy, input int aborting[PORTS]);
            int gap;
            gap = 1;
            // Before returning to the deferred owner, arbitration can visit
            // each other ingress at most once, in cyclic order. Admit all
            // potential contenders as early as possible. Giving future
            // headers an empty pool and ignoring temporary staging blocks can
            // only increase this bound.
            for (int distance = 1; distance < lanes; distance++) begin
                int p;
                p = (winner + distance) % lanes;
                if (earliest_cleanup(p, aborting[p], policy) <= gap)
                    gap++;
            end
            return gap;
        endfunction

        function void verify_cleanup(edge_t e, int winner, input int aborting[PORTS],
                                     ref bit [PORTS-1:0][7:0] touched);
            int unsigned d, remaining, reclaimed;
            frame_state frame;
            return_t expected_return;
            lookup_t expected_lookup;
            bit can_defer, done;
            check(e.cleanup_grant == (winner >= 0), "CLEANUP_GRANT");
            expected_return = '0;
            expected_lookup = '0;
            if (winner >= 0) begin
                d = lane[winner].abort_owner;
                frame = owner[d];
                remaining = frame.chain.size();
                check(e.cleanup_ingress == winner, "CLEANUP_ROTATION");
                check(e.pre_edge <= frame.last_cleanup + 4, "CLEANUP_BOUND");
                frame.last_cleanup = e.pre_edge;
                cleanup_cursor = (winner + 1) % lanes;
                can_defer = !frame.deferred &&
                            e.pre_edge + longint'(latest_cleanup_gap(winner, e.policy, aborting)) <=
                            frame.deadline;
                done = remaining <= 1 && (!can_defer || e.cleanup.done);
                if (remaining != 0) begin
                    reclaimed = frame.chain.pop_front();
                    check(cell_owner[reclaimed] == int'(d), "CLEANUP_OWNER");
                    cell_owner[reclaimed] = -1;
                    expected_return.has_cell = 1;
                    expected_return.cell_id = reclaimed;
                    if (remaining > 1) begin
                        expected_lookup.present = 1;
                        expected_lookup.address = reclaimed;
                        expected_lookup.successor = frame.chain[0];
                    end
                end
                expected_return.present = (remaining != 0) || done;
                expected_return.done = done;
                expected_return.descriptor = d;
                expected_return.qid = frame.qid;
                if (done) begin
                    expected_return.released = frame.demand;
                    check(e.pre_edge <= frame.deadline, "CLEANUP_BOUND");
                    complete_status(frame, FRAME_ERROR, touched);
                    lane[winner].abort_owner = -1;
                    owner[d] = null;
                end else if (remaining <= 1)
                    frame.deferred = 1;
            end
            check(e.cleanup_lookup.present == expected_lookup.present &&
                  (!expected_lookup.present || e.cleanup_lookup == expected_lookup), "CLEANUP_LINK");
            compare_return(e.cleanup, expected_return, "CLEANUP_ACTION");
            compare_return(e.pool_return[lanes], expected_return, "CLEANUP_POOL_RETURN");
        endfunction

        function void compare_return(return_t actual, return_t wanted, string detector);
            check(actual.present == wanted.present && actual.has_cell == wanted.has_cell &&
                  actual.done == wanted.done &&
                  (!wanted.present || (actual.descriptor == wanted.descriptor && actual.qid == wanted.qid)) &&
                  (!wanted.has_cell || actual.cell_id == wanted.cell_id) &&
                  (!wanted.done || actual.released == wanted.released), detector);
        endfunction

        function void retire_component(edge_t e, bit [DESCS-1:0] old_published);
            // TX is a legal component caller. Composition must derive these
            // returns from accepted output and independently checked bindings.
            for (int p = 0; p < lanes; p++) begin
                return_t retired;
                frame_state frame;
                int unsigned removed;
                retired = e.pool_return[p];
                if (!retired.present) begin
                    check(!retired.has_cell && !retired.done, "RETURN_PRESENCE");
                    continue;
                end
                check(retired.descriptor < descriptor_count, "RETURN_DESCRIPTOR");
                if (retired.descriptor >= descriptor_count)
                    continue;
                frame = owner[retired.descriptor];
                check(frame != null && old_published[retired.descriptor] &&
                      retired.has_cell, "RETURN_OWNER");
                if (frame == null || !old_published[retired.descriptor] || frame.chain.size() == 0) begin
                    check(0, "RETURN_OWNER");
                    continue;
                end
                removed = frame.chain.pop_front();
                check(retired.qid == frame.qid && retired.qid / CLASS_COUNT == p &&
                      retired.cell_id == removed &&
                      cell_owner[removed] == int'(retired.descriptor), "RETURN_CELL");
                cell_owner[removed] = -1;
                frame.retired++;
                check(retired.done == (frame.retired == frame.demand), "RETURN_FINAL");
                if (retired.done)
                    owner[retired.descriptor] = null;
            end
        endfunction

        function void verify_publication(edge_t e, pool_t old_pool,
                                         ref bit [PORTS-1:0][7:0] touched);
            publication_t expected;
            frame_state frame;
            expected = '0;
            if (pending_publication >= 0) begin
                frame = owner[pending_publication];
                expected = frame_record(frame);
                expected.descriptor = pending_publication;
                expected.mark = e.policy.ecn_enable[frame.qid] &&
                                old_pool.held[frame.qid] >= e.policy.threshold[frame.qid] &&
                                (frame.header.original_ecn inside {2'b01, 2'b10});
                frame.published = 1;
                complete_status(frame, COMMITTED, touched);
                pending_publication = -1;
            end
            check(same_publication(e.publication, expected), "PUBLICATION");
            check(same_publication(e.queue_append, expected), "QUEUE_APPEND");
        endfunction

        function void verify_capture(edge_t e, int p, int unsigned old_depth, bit pop);
            bit take;
            capture_t item;
            check(e.ready[p] || old_depth == RX_CAPTURE_DEPTH, "READY_MISSING");
            check(!e.ready[p] || old_depth < RX_CAPTURE_DEPTH || pop, "READY_FULL");
            take = e.ready[p] && e.offered[p].valid;
            check(e.capture[p] == take, "CAPTURE");
            if (take) begin
                item.record = e.offered[p];
                item.identity.epoch = epoch;
                item.identity.ingress_port = p;
                if (!lane[p].capture_continuation) begin
                    lane[p].capture_sequence = lane[p].next_sequence;
                    lane[p].next_sequence++;
                end
                item.identity.sequence_id = lane[p].capture_sequence;
                lane[p].captures.push_back(item);
                lane[p].capture_continuation = !e.offered[p].beat.last;
            end
        endfunction

        function void save_status(int p, capture_t item, disposition_code_t code, bit ready);
            status_t new_record;
            int unsigned slot;
            slot = lane[p].status_tail;
            new_record = '0;
            new_record.identity = item.identity;
            new_record.ready = ready;
            new_record.record = '{
                valid: 1, code: code, length: item.record.metadata.length,
                destination: item.record.metadata.destination,
                traffic_class: item.record.metadata.traffic_class,
                tag_value: item.record.metadata.tag_value
            };
            lane[p].status[slot] = new_record;
            lane[p].status_tail = (slot + 1) % RX_DISPOSITION_DEPTH;
            lane[p].status_count++;
        endfunction

        function void pop_status(edge_t e, int p);
            disposition_t pulse;
            bit ready;
            pulse = '0;
            ready = lane[p].status_count != 0 && lane[p].status[lane[p].status_head].ready;
            if (ready) begin
                pulse = lane[p].status[lane[p].status_head].record;
                lane[p].status[lane[p].status_head] = '0;
                lane[p].status_head = (lane[p].status_head + 1) % RX_DISPOSITION_DEPTH;
                lane[p].status_count--;
            end
            check(e.status_pop[p] == ready && same_status(e.pulse[p], pulse), "STATUS_ORDER");
        endfunction

        function void append_bytes(edge_t e, int p, int d, stream_beat_t beat);
            staged_t completed;
            frame_state frame;
            bit closes;
            frame = owner[d];
            for (int b = 0; b < 8; b++) begin
                if (beat.keep[b]) begin
                    lane[p].partial_data[lane[p].partial_bytes*8 +: 8] = beat.data[b*8 +: 8];
                    lane[p].partial_bytes++;
                    frame.consumed++;
                end
            end
            closes = lane[p].partial_bytes == 64 || beat.last;
            check(e.assembly_write[p] && e.assembly_close[p] == closes, "ASSEMBLY");
            if (closes) begin
                completed = '{
                    descriptor: d, position: (frame.consumed - 1) / 64,
                    valid_bytes: lane[p].partial_bytes, bytes: lane[p].partial_data,
                    final_cell: beat.last
                };
                lane[p].staged.push_back(completed);
                lane[p].partial_bytes = 0;
                lane[p].partial_data = '0;
            end
            if (beat.last)
                lane[p].assembly = -1;
        endfunction

        function int install_grant(edge_t e, capture_t item, int p, int j, int r,
                                   verdict_t result, ref pool_t prefix);
            frame_state frame;
            int unsigned d;
            d = int'(e.rank_id[r]);
            check(e.rank_valid[r] && d < descriptor_count && owner[d] == null, "RESERVE_OLD_FREE");
            check(e.reserve[j].present && e.reserve[j].cells == result.demand &&
                  e.reserve[j].qid == result.qid && e.reserve[j].descriptor == d,
                  "RESERVE_COMMIT");
            check(e.installed_owner[p] == e.reserve[j], "RESERVE_DESTINATION");
            if (alarm != "")
                return -1;
            frame = new;
            frame.identity = item.identity;
            frame.header = item.record.metadata;
            frame.qid = result.qid;
            frame.demand = result.demand;
            frame.status_slot = lane[p].status_tail;
            owner[d] = frame;
            lane[p].assembly = int'(d);
            prefix.unreserved -= frame.demand;
            prefix.held[frame.qid] += 11'(frame.demand);
            prefix.free_desc--;
            return int'(d);
        endfunction

        function void verify_decision(edge_t e, int p, int j, capture_t item, verdict_t outcome);
            decision_t observed;
            observed = e.decision[j];
            check(observed.present && observed.ingress_port == p && observed.header == item.record.metadata,
                  "ADMISSION_ORDER");
            check(observed.route_valid == outcome.route_valid &&
                  (!outcome.route_valid || observed.qid == outcome.qid) &&
                  (!(outcome.length_valid && outcome.route_valid) || observed.demand == outcome.demand) &&
                  observed.result == (outcome.granted ? 2'd0 : 2'd1) &&
                  (outcome.granted || observed.reason == outcome.reason), "ADMISSION_RESULT");
            check(outcome.granted || (!e.reserve[j].present && !e.installed_owner[p].present),
                  "REJECT_RESERVATION");
        endfunction

        function void mark_abort(edge_t e, int p, int d);
            frame_state frame;
            abort_t expected;
            if (d < 0) begin
                check(!e.abort_mark[p].present && !e.invalidate[p], "ABORT_PHANTOM");
                return;
            end
            frame = owner[d];
            frame.marked = 1;
            frame.mark_edge = e.pre_edge;
            frame.last_cleanup = e.pre_edge;
            frame.deadline = e.pre_edge + 4 * (frame.chain.size() == 0 ? 64'd1 : longint'(frame.chain.size()));
            expected = '{
                present: 1, descriptor: d, qid: frame.qid,
                reserved_cells: frame.demand, assigned_cells: frame.chain.size(), chain_head: 0
            };
            if (frame.chain.size() != 0)
                expected.chain_head = frame.chain[0];
            check(e.abort_mark[p].present && e.abort_mark[p].descriptor == expected.descriptor &&
                  e.abort_mark[p].qid == expected.qid &&
                  e.abort_mark[p].reserved_cells == expected.reserved_cells &&
                  e.abort_mark[p].assigned_cells == expected.assigned_cells &&
                  (expected.assigned_cells == 0 || e.abort_mark[p].chain_head == expected.chain_head) &&
                  e.invalidate[p], "ABORT_MARK");
            for (int i = lane[p].staged.size() - 1; i >= 0; i--)
                if (lane[p].staged[i].descriptor == d)
                    lane[p].staged.delete(i);
            lane[p].partial_bytes = 0;
            lane[p].partial_data = '0;
            lane[p].assembly = -1;
            lane[p].abort_owner = d;
        endfunction

        function void inspect_active(edge_t e, state_t old_state);
            pool_t prefix;
            bit [DESCS-1:0] old_published;
            bit [PORTS-1:0][7:0] touched;
            int aborting[PORTS];
            int write_winner, cleanup_winner, decision_count, used_ranks, next_cursor;
            staged_t write_word;

            prefix = old_state.pool;
            validate_ranks(e, prefix.free_desc);
            if (alarm != "")
                return;
            write_winner = old_write_winner();
            cleanup_winner = old_cleanup_winner();
            if (write_winner >= 0) begin
                write_word = lane[write_winner].staged[0];
                if (e.write_accept && e.write_offer)
                    write_word = lane[write_winner].staged.pop_front();
            end
            foreach (owner[d])
                old_published[d] = owner[d] != null && owner[d].published;
            for (int p = 0; p < lanes; p++) begin
                aborting[p] = -1;
                pop_status(e, p);
            end
            verify_publication(e, old_state.pool, touched);
            next_cursor = admit_cursor;

            for (int step = 0; step < lanes; step++) begin
                int p, d;
                capture_t item;
                verdict_t outcome;
                bit pop, first, discard, good, needs_slot, header_ready, was_full;
                pop = 0;
                first = 0;
                discard = 0;
                p = (admit_cursor + step) % lanes;
                d = lane[p].assembly;
                was_full = int'(old_state.stage_depth[p]) == RX_STAGING_CELLS;
                if (lane[p].captures.size() != 0) begin
                    item = lane[p].captures[0];
                    if (lane[p].draining) begin
                        pop = 1;
                        discard = 1;
                    end else if (d >= 0) begin
                        good = ingress_policy::well_framed(item.record.beat, owner[d].consumed,
                                                          int'(owner[d].header.length));
                        needs_slot = good && lane[p].partial_bytes == 0;
                        pop = !needs_slot || !was_full ||
                              (write_winner == p && e.write_accept && e.pop[p]);
                        discard = !good;
                    end else if (lane[p].abort_owner < 0 && lane[p].status_count < RX_DISPOSITION_DEPTH) begin
                        outcome = ingress_policy::evaluate(item.record.metadata, e.policy, prefix,
                                                           lanes, capacity, max_length);
                        good = outcome.granted &&
                               ingress_policy::well_framed(item.record.beat, 0, int'(item.record.metadata.length));
                        header_ready = !good || !was_full ||
                                       (write_winner == p && e.write_accept && e.pop[p]);
                        pop = header_ready;
                        first = header_ready;
                        discard = !good;
                    end
                end
                check(e.pop[p] == pop && e.first[p] == first && e.discard[p] == (pop && discard) &&
                      (!pop || e.popped[p] == item.record), "SERVICE");
                check(e.status_insert[p] == first, "STATUS_INSERT");
                if (alarm != "")
                    return;
                if (pop)
                    item = lane[p].captures.pop_front();
                if (first) begin
                    verify_decision(e, p, decision_count, item, outcome);
                    if (decision_count == 0)
                        next_cursor = (p + 1) % lanes;
                    if (outcome.granted) begin
                        d = install_grant(e, item, p, decision_count, used_ranks, outcome, prefix);
                        used_ranks++;
                    end
                    save_status(p, item, outcome.reason, !outcome.granted);
                    decision_count++;
                end else
                    check(!e.installed_owner[p].present, "RESERVE_PHANTOM");
                if (alarm != "")
                    return;
                if (pop && !discard)
                    append_bytes(e, p, d, item.record.beat);
                else begin
                    check(!e.assembly_write[p] && !e.assembly_close[p], "ASSEMBLY_PHANTOM");
                    if (pop) begin
                        lane[p].draining = !item.record.beat.last;
                        if (d >= 0)
                            aborting[p] = d;
                    end
                end
                verify_capture(e, p, int'(old_state.capture_depth[p]), pop);
            end

            admit_cursor = next_cursor;
            for (int j = decision_count; j < PORTS; j++)
                check(!e.decision[j].present && !e.reserve[j].present, "ADMISSION_EXTRA");
            for (int p = lanes; p < PORTS; p++) begin
                check(!e.ready[p] && !e.capture[p] && !e.pop[p] && !e.first[p] && !e.discard[p] &&
                      !e.pulse[p].valid && !e.installed_owner[p].present && !e.abort_mark[p].present &&
                      !e.assembly_write[p] && !e.assembly_close[p] && !e.invalidate[p] &&
                      !e.status_insert[p] && !e.status_pop[p], "INACTIVE_LANE");
            end
            verify_write(e, write_winner, write_word, write_winner >= 0 ? aborting[write_winner] : -1);
            if (alarm != "")
                return;
            retire_component(e, old_published);
            verify_cleanup(e, cleanup_winner, aborting, touched);
            for (int p = lanes + 1; p <= PORTS; p++)
                check(!e.pool_return[p].present && !e.pool_return[p].has_cell &&
                      !e.pool_return[p].done, "RETURN_EXTRA_LANE");
            for (int p = 0; p < lanes; p++) begin
                mark_abort(e, p, aborting[p]);
                if (lane[p].abort_owner >= 0)
                    check(e.pre_edge < owner[lane[p].abort_owner].deadline, "CLEANUP_BOUND");
            end
            check(e.status_ready_write == touched, "STATUS_COMPLETE");
        endfunction

        function string observe(edge_t e);
            state_t modeled;
            bit was_idle;
            alarm = "";
            check(e.pre_edge == expected_edge && e.settled_edge == e.pre_edge, "EDGE_ASSOCIATION");
            expected_edge++;
            if (alarm != "")
                return alarm;
            if (e.reset_assertion) begin
                check(!e.rst_n, "RESET_LEVEL");
                epoch++;
                foreach (owner[d])
                    canceled_descriptors += int'(owner[d] != null);
                foreach (cell_owner[c])
                    canceled_cells += int'(cell_owner[c] >= 0);
                foreach (lane[p]) begin
                    canceled_statuses += lane[p].status_count;
                    canceled_beats += lane[p].captures.size();
                end
                clear_epoch();
                resetting = 1;
                reset_rises = 0;
                check(quiescent(e), "RESET_STALE_ACTION");
                check(e.settled == snapshot(), "RESET_STATE");
                return alarm;
            end
            if (!e.rst_n) begin
                check(resetting, "RESET_MISSING_ASSERTION");
                reset_rises++;
                check(quiescent(e), "RESET_STALE_ACTION");
                check(e.settled == snapshot(), "RESET_STATE");
                return alarm;
            end
            if (resetting) begin
                check(reset_rises >= 2, "RESET_WIDTH");
                resetting = 0;
            end
            modeled = snapshot();
            check(e.old.admit_cursor == admit_cursor && e.old.write_cursor == write_cursor &&
                  e.old.cleanup_cursor == cleanup_cursor, "OLD_CURSOR");
            check(e.old == modeled, "OLD_STATE");
            if (alarm != "")
                return alarm;
            was_idle = idle();
            if (!initialized)
                check(e.policy == previous_policy, "RESET_DEFAULTS");
            check_policy(e.policy, was_idle);
            for (int p = 0; p < lanes; p++) begin
                if (lane[p].holding)
                    check(e.offered[p] == lane[p].held_offer, "SOURCE_HOLD");
                lane[p].holding = e.offered[p].valid && !e.ready[p];
                lane[p].held_offer = e.offered[p];
            end
            if (!initialized) begin
                check(quiescent(e), "PRE_RUN_ACTION");
                initialized = 1;
            end else begin
                if (running)
                    inspect_active(e, modeled);
                else
                    check(quiescent(e), "INACTIVE_ACTION");
                if (e.run_enable != running) begin
                    check(was_idle && (!running || e.capture == '0), "CALLER_RUN");
                    running = e.run_enable;
                end
            end
            modeled = snapshot();
            check(e.settled.admit_cursor == admit_cursor && e.settled.write_cursor == write_cursor &&
                  e.settled.cleanup_cursor == cleanup_cursor, "NEXT_CURSOR");
            check(e.settled.pool == modeled.pool, "SETTLED_POOL");
            check(e.settled == modeled, "SETTLED_STATE");
            return alarm;
        endfunction

        function string finish();
            return idle() ? "" : "NONEMPTY_SHUTDOWN";
        endfunction
    endclass
endpackage
