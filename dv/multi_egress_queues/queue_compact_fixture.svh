// The ring and caller stand-ins supply fixture signals. Only these compact
// records cross the observation boundary during preparation.
    int unsigned fixture_cycle;

    `include "queue_compact_boundary.svh"

    function automatic compact_views_t compact_view(queue_views_t view);
        compact_views_t result;
        result.active = view.active;
        foreach (result.heads[qid]) begin
            compact_publication_t record = compact_record(view.queue_state[qid].head);
            result.heads[qid] = {record.present, record.desc, record.metadata};
            result.depth[qid] = view.queue_state[qid].depth;
        end
        return result;
    endfunction

    assign observation.compact_offered = compact_record(caller.request.publication);
    assign observation.compact_views = observation.compact_commits.settled;

    task automatic record_compact(caller_t request, queue_views_t old_view,
                                 edge_batch_t raw, queue_views_t new_view);
        compact_commits_t sampled = '0;
        modeled_actions_t modeled = '0;
        sampled.settled = compact_view(new_view);
        sampled.commit_cycle = fixture_cycle;
        if (observation.reset_n) begin
            sampled.valid = 1;
            sampled.appended = compact_record(raw.publication);
            foreach (raw.dispatch[lane]) begin
                dispatch_t pop = raw.dispatch[lane];
                if (pop.present) begin
                    sampled.dispatches[lane] = {1'b1, pop.owner.qid, pop.owner.desc};
                    sampled.bindings[lane] = compact_record(old_view.queue_state[pop.owner.qid].head);
                end
            end
            modeled = compact_caller_actions(request, raw);
            if (caller.poison_absent) poison_compact(sampled);
            corrupt_compact(caller.fault, compact_view(old_view), sampled, modeled);
        end
        if (caller.fault == RESET_COMMIT && !observation.reset_n)
            sampled.dispatches[0].present = 1;
        observation.compact_commits <= sampled;
        observation.modeled <= modeled;
    endtask

    always @(posedge observation.clk) fixture_cycle <= fixture_cycle + 1;
