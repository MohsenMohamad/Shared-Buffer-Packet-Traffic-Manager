// Passive queue observation and modeled component callers.
module queue_production(queue_caller_if caller, queue_observation_if observation);
    import queue_types::*;

    tm_queue_pkg::selection_t [N_TX-1:0] select_head;
    compact_publication_t offered, published;
    compact_dispatches_t dispatched;
    compact_bindings_t binding;
    compact_views_t live_views;

    compact_commits_t sampled;
    compact_views_t sampled_before;
    modeled_actions_t sampled_modeled;
    detector_t sampled_fault;
    bit sampled_poison;
    int unsigned cycle;
    int remaining[N_DESC];

    tm_queues #(.PROFILE(PROFILE)) dut (
        .clk(observation.clk), .rst_n(observation.reset_n),
        .publication(offered), .select_head, .published, .dispatched,
        .binding, .head(live_views.heads), .active(live_views.active), .depth(live_views.depth)
    );

    assign offered = compact_record(caller.request.publication);
    assign observation.compact_offered = offered;
    assign observation.compact_views = live_views;
    for (genvar lane = 0; lane < N_TX; lane++) begin : g_select
        assign select_head[lane] = '{caller.request.selected[lane].valid,
                                    class_id_t'(caller.request.selected[lane].qid)};
        assign observation.selected[lane] = '{select_head[lane].present,
                                              {tx_id_t'(lane), select_head[lane].traffic_class}};
    end

    `include "queue_fixture_events.svh"
    `include "queue_compact_boundary.svh"

    initial begin
        if ($bits(dut.publication) != $bits(compact_publication_t) ||
            $bits(dut.published) != $bits(compact_publication_t) ||
            $bits(dut.head[0]) != $bits(compact_head_t) ||
            $bits(dut.binding[0]) != $bits(compact_binding_t) ||
            $bits(dut.dispatched[0]) != $bits(compact_dispatch_t))
            $fatal(1, "QUEUE_COMPACT_ABI production port widths");
    end

    // Capture real offers and combinational commit ports at the active edge.
    // The caller-side events are modeled and independently packed.
    always @(posedge observation.clk) begin
        automatic edge_batch_t modeled_batch = '0;
        automatic caller_t request = caller.request;

        sampled.valid <= observation.reset_n;
        sampled.commit_cycle <= cycle;
        sampled.appended <= published;
        sampled.dispatches <= dispatched;
        sampled.bindings <= binding;
        sampled_before <= live_views;
        sampled_fault <= caller.fault;
        sampled_poison <= caller.poison_absent;
        cycle <= cycle + 1;

        if (!observation.reset_n) begin
            foreach (remaining[id]) remaining[id] = 0;
            sampled_modeled <= '0;
        end else begin
            retire(request, modeled_batch, remaining);
            modeled_batch.admission[0] = request.admission;
            if (request.admission.present && request.admission.result == tm_multi_fixed::GRANT)
                remaining[request.admission.desc] = int'(request.admission.requested);
            sampled_modeled <= compact_caller_actions(request, modeled_batch);
        end
    end

    // Sample actual settled state after nonblocking updates in the monitor.
    // The checker-negative overlay edits only the sampled observation.
    always_comb begin
        automatic compact_commits_t commit = sampled;
        automatic modeled_actions_t modeled = sampled_modeled;
        commit.settled = live_views;
        if (sampled.valid) begin
            if (sampled_poison) poison_compact(commit);
            corrupt_compact(sampled_fault, sampled_before, commit, modeled);
        end
        if (sampled_fault == RESET_COMMIT && !sampled.valid)
            commit.dispatches[0].present = 1;
        observation.compact_commits = commit;
        observation.modeled = modeled;
    end
endmodule
