// Queue events come from tm_queues. The caller model supplies admission,
// cell-last TX retirement, and abort/cleanup events at the component boundary.
module queue_production(queue_caller_if caller, queue_observation_if observation);
    import queue_types::*;
    import tm_multi_fixed::epoch_t;

    tm_queue_pkg::selection_t [N_TX-1:0] select_head;
    publication_t published;
    dispatches_t dispatched;
    publication_t [N_TX-1:0] binding_commit;
    publication_t [N_Q-1:0] head;
    desc_count_t [N_Q-1:0] depth;
    logic [N_Q-1:0] active;

    edge_batch_t sampled_batch;
    queue_views_t sampled_before;
    caller_t sampled_request;
    detector_t sampled_fault;
    bit sampled_poison;
    int remaining[N_DESC];

    tm_queues #(.PROFILE(PROFILE)) dut (
        .clk(observation.clk), .rst_n(observation.reset_n),
        .publication(observation.published), .select_head, .published,
        .dispatched, .binding(binding_commit), .head, .active, .depth
    );

    assign observation.published = caller.request.publication;
    for (genvar lane = 0; lane < N_TX; lane++) begin : g_select
        assign select_head[lane] = '{caller.request.selected[lane].valid,
                                    class_id_t'(caller.request.selected[lane].qid)};
        assign observation.selected[lane] = '{select_head[lane].present,
                                              {tx_id_t'(lane), select_head[lane].traffic_class}};
    end

    function automatic queue_views_t read_views();
        queue_views_t result;
        result.active = active;
        for (int qid = 0; qid < N_Q; qid++)
            result.queue_state[qid] = '{depth[qid], head[qid]};
        return result;
    endfunction

    `include "queue_fixture_events.svh"

    // Snapshot the actual combinational commit ports before the DUT updates.
    always @(posedge observation.clk) begin
        automatic edge_batch_t batch = '0;
        automatic caller_t request = caller.request;
        observation.binding_commit <= binding_commit;
        sampled_before <= read_views();
        sampled_request <= request;
        sampled_fault <= caller.fault;
        sampled_poison <= caller.poison_absent;
        if (!observation.reset_n) begin
            foreach (remaining[id]) remaining[id] = 0;
        end else begin
            batch.present = 1;
            batch.epoch = observation.epoch;
            retire(request, batch, remaining);
            batch.admission[0] = request.admission;
            batch.abort_mark[request.abort_mark.owner.frame.source] = request.abort_mark;
            if (request.admission.present)
                remaining[request.admission.desc] = int'(request.admission.requested);
        end
        batch.publication = published;
        batch.dispatch = dispatched;
        sampled_batch <= batch;
    end

    // Settlement exposes the production head, depth and active registers.
    // Observation negatives perturb this snapshot only. RTL mutations run
    // with LEGAL and see the unmodified DUT ports throughout.
    always_comb begin
        automatic edge_batch_t batch = sampled_batch;
        automatic queue_views_t view = read_views();
        if (sampled_batch.present) begin
            if (sampled_poison) poison(batch, view);
            corrupt(sampled_fault, sampled_request, sampled_before, batch, view);
        end
        observation.batch = batch;
        observation.views = view;
    end
endmodule
