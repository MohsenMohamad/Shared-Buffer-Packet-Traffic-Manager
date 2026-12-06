    function compact_metadata_t expected_metadata(publication_t entry);
        return {entry.owner.frame.source, entry.owner.tag_value, entry.head,
                entry.cells, entry.length, entry.original_ecn, entry.mark_request};
    endfunction

    function bit publication_matches(compact_publication_t actual, publication_t expected);
        return actual.present === expected.present &&
            (!expected.present || (actual.qid === expected.owner.qid &&
             actual.desc === expected.owner.desc && actual.metadata === expected_metadata(expected)));
    endfunction

    function detector_t check_views(compact_views_t actual, bit pre_edge,
                                    selections_t popped, publication_t publication);
        foreach (actual.heads[qid]) begin
            publication_t expected = fifo.head(qid);
            compact_head_t head = actual.heads[qid];
            bit exchange = popped[qid/N_CLASS].valid &&
                popped[qid/N_CLASS].qid == qid_t'(qid) &&
                publication.present && publication.owner.qid == qid_t'(qid);
            if (!pre_edge && exchange && fifo.size(qid) == 1 && actual.depth[qid] == 0)
                return LOST_EXCHANGE;
            if (int'(actual.depth[qid]) != fifo.size(qid)) return pre_edge ? OLD_HEAD : DEPTH;
            if (head.present !== expected.present) return pre_edge ? OLD_HEAD : HEAD_IDENTITY;
            if (expected.present && head.desc !== expected.owner.desc) begin
                if (!pre_edge && popped[qid/N_CLASS].valid &&
                    popped[qid/N_CLASS].qid == qid_t'(qid)) return WRONG_SUCCESSOR;
                return pre_edge ? OLD_HEAD : HEAD_IDENTITY;
            end
            if (expected.present && head.metadata !== expected_metadata(expected))
                return STALE_METADATA;
            if (actual.active[qid] !== expected.present) return ACTIVE_DRIFT;
        end
        return LEGAL;
    endfunction

    function detector_t check_reset(compact_observed_t observed);
        compact_commits_t commit = observed.commits;
        if (!in_reset) reset_edges = 0;
        in_reset = 1;
        reset_edges++;
        for (int qid = 0; qid < N_Q; qid++)
            if (fifo.size(qid) > 0) checked_coverage.reset_with_live_queue();
        fifo.reset();
        ledger.reset();
        if (commit.valid || commit.appended.present) return RESET_COMMIT;
        foreach (commit.dispatches[lane])
            if (commit.dispatches[lane].present || commit.bindings[lane].present)
                return RESET_COMMIT;
        if (check_views(commit.settled, 1, '0, '0) != LEGAL) return RESET_STATE;
        return LEGAL;
    endfunction

    function detector_t check_dispatch(int lane, selection_t selection,
                                       compact_dispatch_t pop, compact_binding_t binding,
                                       publication_t due, output publication_t expected);
        expected = '0;
        if (selection.valid) begin
            if (lane_of(selection.qid) != lane) return SAMPLE;
            if (!ledger.slot_available(lane)) return TX_SLOT;
            expected = fifo.head(int'(selection.qid));
        end
        if (pop.present !== expected.present) begin
            if (expected.present && lane == N_TX-1) return DROPPED_HIGH_LANE;
            if (!expected.present && selection.valid && due.present &&
                selection.qid == due.owner.qid) return BYPASS;
            return DISPATCH;
        end
        if (expected.present) begin
            if (lane_of(pop.qid) != lane ||
                (binding.present && lane_of(binding.qid) != lane)) return WRONG_EGRESS;
            if (pop.qid !== expected.owner.qid) return DISPATCH;
            if (pop.desc !== expected.owner.desc) return WRONG_DESCRIPTOR;
            if (ledger.owner[expected.owner.desc].phase != QUEUED) return LIFETIME;
        end
        if (!publication_matches(binding, expected)) return BINDING_METADATA;
        return LEGAL;
    endfunction

`ifdef QUEUE_PRODUCTION
    function void record_mutation_triggers(selections_t selected, publication_t due);
        foreach (selected[lane]) begin
            int qid = int'(selected[lane].qid);
            int old_depth;
            if (!selected[lane].valid || lane_of(selected[lane].qid) != lane ||
                !ledger.slot_available(lane)) continue;
            old_depth = fifo.size(qid);
            if (due.present && due.owner.qid == selected[lane].qid && old_depth == 0 &&
                ledger.owner[due.owner.desc].phase == RECEIVING)
                legal_trigger[0] = 1;
            if (old_depth > 0 && ledger.owner[fifo.head(qid).owner.desc].phase == QUEUED) begin
                if (old_depth > 1) legal_trigger[1] = 1;
                if (lane == N_TX-1) legal_trigger[2] = 1;
            end
        end
    endfunction
`endif

    function detector_t check_edge(compact_observed_t observed);
        compact_commits_t commit = observed.commits;
        modeled_actions_t events = observed.modeled;
        publication_t expected_publication;
        publication_t expected_bind[N_TX];
        selections_t dispatched = '0;
        detector_t result;
        int old_depth_class = 0;
        int old_count = 0;
        int relation = 0;
        int reuse = 0;
        if (observed.cycle !== samples) return SAMPLE;
        if (!observed.reset_n) return check_reset(observed);
        if (in_reset) begin
            if (reset_edges < 2 || used_epochs.exists(observed.epoch)) return RESET_STATE;
            in_reset = 0;
            epoch = observed.epoch;
            used_epochs[epoch] = 1;
        end
        if (observed.epoch !== epoch) return SAMPLE;
        if (!commit.valid) return NO_SAMPLE;
        if (commit.commit_cycle < observed.cycle) return DUPLICATE_SAMPLE;
        if (commit.commit_cycle !== observed.cycle) return SAMPLE;

        result = check_views(observed.before_edge, 1, '0, '0);
        if (result != LEGAL) return result;
        if (!ledger.valid_returns(events)) return LIFETIME;
        if (events.final_write.present && !ledger.valid_write(events.final_write)) return LIFETIME;
        expected_publication = ledger.due_publication();
        if (!publication_matches(observed.offered, expected_publication) ||
            !publication_matches(commit.appended, expected_publication)) return PUBLICATION_COMMIT;

        for (int qid = 0; qid < N_Q; qid++) old_count += fifo.size(qid);
        if (expected_publication.present) begin
            int old_depth = fifo.size(int'(expected_publication.owner.qid));
            old_depth_class = old_depth > 1 ? 2 : old_depth;
            reuse = ledger.reuse(expected_publication.owner.desc, epoch);
        end
`ifdef QUEUE_PRODUCTION
        record_mutation_triggers(observed.selected, expected_publication);
`endif
        foreach (commit.dispatches[lane]) begin
            result = check_dispatch(lane, observed.selected[lane], commit.dispatches[lane],
                                    commit.bindings[lane], expected_publication, expected_bind[lane]);
            if (result != LEGAL) return result;
            if (!commit.dispatches[lane].present) continue;
            dispatched[lane] = {1'b1, commit.dispatches[lane].qid};
            if (expected_publication.present) begin
                if (commit.dispatches[lane].qid == expected_publication.owner.qid) relation = 1;
                else if (relation == 0) relation = 2;
            end
        end

        // Check grants before returns. Consume old captures before indexing new first beats.
        if (events.admission.present && !ledger.admit(events.admission)) return ADMISSION;
        if (events.capture.present) ledger.capture(events.capture, epoch);
        if (events.abort_mark.present && !ledger.abort_frame(events.abort_mark)) return LIFETIME;
        ledger.apply_returns(events);
        foreach (dispatched[lane]) begin
            if (!dispatched[lane].valid) continue;
            fifo.pop(int'(expected_bind[lane].owner.qid));
            ledger.bind_head(lane, expected_bind[lane].owner.desc);
        end
        if (commit.appended.present) begin
            fifo.append(expected_publication);
            ledger.publish(expected_publication, epoch);
        end
        ledger.due = events.final_write;
        result = check_views(commit.settled, 0, dispatched, expected_publication);
        if (result != LEGAL) return result;

        foreach (commit.bindings[lane])
            for (int other = 0; other < lane; other++)
                if (commit.bindings[lane].present && commit.bindings[other].present &&
                    commit.bindings[lane].metadata.tag_value == commit.bindings[other].metadata.tag_value &&
                    expected_bind[lane].owner.frame != expected_bind[other].owner.frame)
                    repeated_tag_binds = 1;
        if (commit.appended.present || dispatched != '0) active_edges++;
        checked_coverage.sample_checked(observed.selected, dispatched, commit.appended.present,
                                       commit.appended.qid, commit.appended.desc,
                                       int'({commit.appended.metadata.original_ecn,
                                             commit.appended.metadata.mark_request}),
                                       events.cleanup.present, old_depth_class, relation, reuse, old_count);
        return LEGAL;
    endfunction
