class queue_scoreboard extends uvm_subscriber #(queue_sample);
    queue_model fifo;
`ifdef QUEUE_COMPACT_PREPARATION
    compact_caller_ledger ledger;
    bit repeated_tag_binds;
`else
    caller_model pool;
`endif
    queue_coverage checked_coverage;
    int unsigned samples;
    int unsigned active_edges;
    detector_t last_detector;
`ifdef QUEUE_PRODUCTION
    bit [2:0] legal_trigger;
`endif
    local int capture_file;
    local int replay_file;
    local int reset_edges;
    local bit in_reset = 1;
    local bit epoch_started;
    local bit used_epochs[epoch_t];
    local epoch_t epoch;
    local bit sequence_seen[N_RX];
    local frame_sequence_t last_sequence[N_RX];

    function new(string name, uvm_component parent);
        super.new(name, parent);
        fifo = new;
`ifdef QUEUE_COMPACT_PREPARATION
        ledger = new;
`else
        pool = new;
`endif
        checked_coverage = new;
    endfunction

    function void configure_replay(string capture_path, string replay_path);
        if (capture_path != "") begin
            capture_file = $fopen(capture_path, "w");
            if (capture_file == 0) $fatal(1, "QUEUE_CAPTURE open failed");
        end
        if (replay_path != "") begin
            replay_file = $fopen(replay_path, "r");
            if (replay_file == 0) $fatal(1, "QUEUE_REPLAY open failed");
        end
    endfunction

    function void finish_replay();
        if (capture_file != 0) begin
            $fclose(capture_file);
            capture_file = 0;
        end
        if (replay_file != 0) begin
            queue_sample_data_t extra;
            if ($fscanf(replay_file, "%h", extra) != -1 || !$feof(replay_file))
                $fatal(1, "QUEUE_REPLAY unconsumed or malformed sample");
            $fclose(replay_file);
            replay_file = 0;
            $display("QUEUE_EXACT_REPLAY %0d samples", samples);
        end
    endfunction

    function void write(queue_sample item);
        queue_sample_data_t observed = item.read();
        if (capture_file != 0) $fdisplay(capture_file, "%h", observed);
        if (replay_file != 0) begin
            queue_sample_data_t baseline;
            if ($fscanf(replay_file, "%h", baseline) != 1 || baseline !== observed)
                $fatal(1, "QUEUE_REPLAY mismatch cycle=%0d", samples);
        end
`ifdef QUEUE_PRODUCTION
        legal_trigger = '0;
        if (observed.reset_n && check_grants(observed.events) && check_returns(observed.events)) begin
            foreach (observed.selected[lane]) begin
                selection_t selected = observed.selected[lane];
                publication_t offered = observed.published;
                int qid = int'(selected.qid);
                if (!selected.valid || !binding_opportunity(lane)) continue;
                if (offered.present && offered.owner.qid == selected.qid && fifo.size(qid) == 0 &&
                    pool.matches_owner(offered.owner, RECEIVING)) legal_trigger[0] = 1;
                if (fifo.size(qid) > 1 && pool.matches_owner(fifo.head(qid).owner, QUEUED))
                    legal_trigger[1] = 1;
                if (lane == N_TX-1 && fifo.size(qid) > 0 &&
                    pool.matches_owner(fifo.head(qid).owner, QUEUED)) legal_trigger[2] = 1;
            end
        end
`endif
        last_detector = check_edge(observed);
        samples++;
    endfunction

`ifdef QUEUE_COMPACT_PREPARATION
    `include "queue_compact_scoreboard.svh"
`else
    function detector_t check_views(queue_views_t observed, bit before_update,
                                    selections_t selected, publication_t publication);
        for (int qid = 0; qid < N_Q; qid++) begin
            publication_t expected = fifo.head(qid);
            queue_view_t view = observed.queue_state[qid];
            bit popped = selected[qid/N_CLASS].valid && int'(selected[qid/N_CLASS].qid) == qid;
            if (!before_update && popped && publication.present &&
                int'(publication.owner.qid) == qid && fifo.size(qid) == 1 && view.depth == 0)
                return LOST_EXCHANGE;
            if (int'(view.depth) != fifo.size(qid))
                return before_update ? OLD_HEAD : DEPTH;
            if (view.head.present !== expected.present)
                return before_update ? OLD_HEAD : HEAD_IDENTITY;
            if (expected.present && view.head.owner !== expected.owner) begin
                if (!before_update && popped && (!publication.present ||
                    int'(publication.owner.qid) != qid || fifo.size(qid) > 1))
                    return WRONG_SUCCESSOR;
                return before_update ? OLD_HEAD : HEAD_IDENTITY;
            end
            if (expected.present && view.head !== expected) return STALE_METADATA;
            if (observed.active[qid] !== expected.present) return ACTIVE_DRIFT;
        end
        return LEGAL;
    endfunction

    function bit check_grants(edge_batch_t batch);
        bit [N_DESC-1:0] granted;
        bit [N_RX-1:0] ingress_granted;
        int reserved = pool.allocated();
        foreach (batch.admission[lane]) begin
            admission_t grant = batch.admission[lane];
            int id = int'(grant.desc);
            int source = int'(grant.frame.source);
            if (!grant.present || grant.result != GRANT) continue;
            if (!grant.qid_valid || grant.frame.epoch !== epoch || granted[id] ||
                ingress_granted[source] ||
                (sequence_seen[source] && grant.frame.sequence_number <= last_sequence[source]) ||
                pool.ownership[id] != FREE || grant.requested == 0) return 0;
            granted[id] = 1;
            ingress_granted[source] = 1;
            reserved += int'(grant.requested);
        end
        return reserved <= N_CELL;
    endfunction

    function bit check_returns(edge_batch_t batch);
        for (int lane = 0; lane < N_TX; lane++) begin
            cell_return_t cell_return = batch.cell_return[lane];
            descriptor_return_t id_return = batch.descriptor_return[lane];
            egress_service_t beat = batch.egress_service[lane];
            int id = int'(cell_return.owner.desc);
            if (cell_return.present !== (beat.present && beat.cell_last) ||
                id_return.present !== (beat.present && beat.frame_last)) return 0;
            if (!cell_return.present) begin
                if (id_return.present) return 0;
                continue;
            end
            if (!pool.matches_owner(cell_return.owner, TRANSMITTING) ||
                lane_of(cell_return.owner.qid) != lane ||
                beat.owner !== cell_return.owner || beat.address !== cell_return.address ||
                (pool.credit[id] == 1) != id_return.present ||
                (id_return.present && id_return.owner !== cell_return.owner)) return 0;
        end
        if (batch.descriptor_return[N_TX].present !== (batch.cleanup.present && batch.cleanup.done))
            return 0;
        if (batch.cell_return[N_TX].present && (!batch.cleanup.present ||
            batch.cell_return[N_TX].owner !== batch.cleanup.owner)) return 0;
        if (batch.cleanup.present) begin
            int id = int'(batch.cleanup.owner.desc);
            if (!pool.matches_owner(batch.cleanup.owner, ABORTING)) return 0;
            if (batch.cleanup.done && (batch.descriptor_return[N_TX].owner !== batch.cleanup.owner ||
                int'(batch.cleanup.released) != pool.credit[id])) return 0;
            if (!batch.cleanup.done && !batch.cell_return[N_TX].present) return 0;
        end
        return 1;
    endfunction

    function bit apply_caller_events(edge_batch_t batch);
        foreach (batch.admission[lane]) begin
            admission_t grant = batch.admission[lane];
            if (!grant.present || grant.result != GRANT) continue;
            pool.reserve(grant);
            sequence_seen[grant.frame.source] = 1;
            last_sequence[grant.frame.source] = grant.frame.sequence_number;
        end
        foreach (batch.abort_mark[lane]) begin
            abort_mark_t abort_event = batch.abort_mark[lane];
            int id = int'(abort_event.owner.desc);
            if (!abort_event.present) continue;
            if (!pool.matches_owner(abort_event.owner, RECEIVING) ||
                abort_event.owner.frame.source != rx_id_t'(lane) ||
                int'(abort_event.reserved) != pool.credit[id]) return 0;
            pool.ownership[id] = ABORTING;
        end
        for (int lane = 0; lane < N_TX; lane++)
            if (batch.cell_return[lane].present)
                pool.return_credit(int'(batch.cell_return[lane].owner.desc),
                                   batch.descriptor_return[lane].present);
        if (batch.cleanup.present && batch.cleanup.done)
            pool.cleanup(int'(batch.cleanup.owner.desc));
        return 1;
    endfunction

`ifdef QUEUE_PRODUCTION
    // The modeled TX caller owns slot eligibility. Count old bindings before
    // any retirement, including when the active frame retires on this edge.
    function bit binding_opportunity(int lane);
        int bound = 0;
        foreach (pool.ownership[id]) begin
            if (pool.ownership[id] == TRANSMITTING && lane_of(pool.owner[id].qid) == lane) begin
                bound++;
                if (bound > 1 || pool.beats_remaining[id] > 16) return 0;
            end
        end
        return 1;
    endfunction
`endif

    function detector_t check_edge(observed_t observed);
        edge_batch_t batch = observed.events;
        publication_t publication = observed.published;
        int pub_qid = int'(publication.owner.qid);
        dispatches_t expected = '0;
        selections_t accepted = '0;
        detector_t result;
        int old_depth_class = 0;
        int relation = 0;
        int reuse = 0;
        int old_total = 0;
        if (observed.cycle !== samples) return SAMPLE;
        if (!observed.reset_n) begin
            if (!in_reset) reset_edges = 0;
            in_reset = 1;
            reset_edges++;
            for (int qid = 0; qid < N_Q; qid++)
                if (fifo.size(qid) > 0) checked_coverage.reset_with_live_queue();
            fifo.reset();
            pool.reset_live();
            foreach (sequence_seen[source]) sequence_seen[source] = 0;
`ifdef QUEUE_PRODUCTION
            if (batch.publication.present) return RESET_STATE;
            foreach (batch.dispatch[lane])
                if (batch.dispatch[lane].present || observed.binding_commit[lane].present)
                    return RESET_STATE;
`endif
            if (batch.present || check_views(observed.after_edge, 1, '0, '0) != LEGAL)
                return RESET_STATE;
            return LEGAL;
        end
        if (in_reset) begin
            if (reset_edges < 2 || used_epochs.exists(observed.epoch)) return RESET_STATE;
            in_reset = 0;
            epoch_started = 1;
            epoch = observed.epoch;
            used_epochs[epoch] = 1;
        end
        if (!epoch_started || batch.present !== 1'b1 || batch.epoch !== epoch || observed.epoch !== epoch)
            return SAMPLE;
        if (batch.publication.present !== publication.present ||
            (publication.present && batch.publication !== publication)) return SAMPLE;
        result = check_views(observed.before_edge, 1, '0, '0);
        if (result != LEGAL) return result;
        if (!check_grants(batch) || !check_returns(batch)) return LIFETIME;
        for (int qid = 0; qid < N_Q; qid++) old_total += fifo.size(qid);
        if (publication.present) begin
            int id = int'(publication.owner.desc);
            int old_depth = fifo.size(pub_qid);
            if (!pool.matches_owner(publication.owner, RECEIVING) ||
                publication.owner.frame.epoch !== epoch ||
                int'(publication.cells) != pool.credit[id] ||
                publication.cells == 0 || int'(publication.length) < MIN_FRAME_BYTES ||
                int'(publication.length) > MAX_FRAME_BYTES ||
                (int'(publication.length) + 63) / 64 != int'(publication.cells))
                return LIFETIME;
            old_depth_class = old_depth > 1 ? 2 : old_depth;
            reuse = pool.reuse(id, epoch);
        end
        foreach (observed.selected[lane]) begin
            selection_t selection = observed.selected[lane];
            publication_t old_head;
            if (!selection.valid) continue;
            if (lane_of(selection.qid) != lane) return SAMPLE;
            old_head = fifo.head(int'(selection.qid));
            if (old_head.present) begin
                if (!pool.matches_owner(old_head.owner, QUEUED)) return LIFETIME;
                expected[lane] = {1'b1, old_head.owner, old_head.length};
                accepted[lane] = selection;
                if (publication.present) begin
                    if (selection.qid == publication.owner.qid) relation = 1;
                    else if (relation == 0) relation = 2;
                end
            end else if (publication.present && selection.qid == publication.owner.qid &&
                         batch.dispatch[lane].present) begin
                return BYPASS;
            end
        end
        foreach (expected[lane]) begin
            if (expected[lane].present !== batch.dispatch[lane].present)
                return expected[lane].present && lane == N_TX-1 ? DROPPED_HIGH_LANE : DISPATCH;
            if (expected[lane].present && expected[lane] !== batch.dispatch[lane])
                return DISPATCH;
`ifdef QUEUE_PRODUCTION
            if (expected[lane].present && !binding_opportunity(lane)) return TX_SLOT;
            if (expected[lane].present !== observed.binding_commit[lane].present ||
                (expected[lane].present &&
                 observed.binding_commit[lane] !== fifo.head(int'(expected[lane].owner.qid))))
                return BINDING_METADATA;
`endif
        end
        if (!apply_caller_events(batch)) return LIFETIME;
        foreach (batch.dispatch[lane]) begin
            dispatch_t commit = batch.dispatch[lane];
            if (!commit.present) continue;
            fifo.pop(int'(commit.owner.qid));
            pool.ownership[commit.owner.desc] = TRANSMITTING;
        end
        if (batch.publication.present) begin
            if (!pool.matches_owner(batch.publication.owner, RECEIVING)) return LIFETIME;
            fifo.append(publication);
            pool.publish(publication);
        end
        result = check_views(observed.after_edge, 0, accepted, publication);
        if (result != LEGAL) return result;
        if (publication.present || expected != '0) active_edges++;
        checked_coverage.sample(observed, old_depth_class, relation, reuse, old_total);
        return LEGAL;
    endfunction

`endif

    function bit drained();
        for (int qid = 0; qid < N_Q; qid++)
            if (fifo.size(qid) != 0) return 0;
`ifdef QUEUE_COMPACT_PREPARATION
        return ledger.drained();
`else
        return pool.drained();
`endif
    endfunction
endclass
