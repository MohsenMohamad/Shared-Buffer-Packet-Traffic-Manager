interface queue_caller_if;
    import queue_types::*;
    caller_t request;
    detector_t fault = LEGAL;
    logic poison_absent;
endinterface

// Executable semantic observation adapter for preparation. The ring state is
// exercise stimulus for the passive monitor, not a source of expectations.
module queue_fixture(queue_caller_if caller, queue_observation_if observation);
    import queue_types::*;
    publication_t entries[N_Q][N_DESC];
    int read_position[N_Q];
    int write_position[N_Q];
    int occupied[N_Q];
    int remaining[N_DESC];

    assign observation.selected = caller.request.selected;
    assign observation.published = caller.request.publication;

    function automatic queue_views_t views();
        queue_views_t result = '0;
        for (int qid = 0; qid < N_Q; qid++) begin
            result.active[qid] = occupied[qid] != 0;
            result.queue_state[qid].depth = desc_count_t'(occupied[qid]);
            if (occupied[qid] != 0)
                result.queue_state[qid].head = entries[qid][read_position[qid]];
        end
        return result;
    endfunction

    `include "queue_fixture_events.svh"

    always @(posedge observation.clk or negedge observation.reset_n) begin
        automatic edge_batch_t batch = '0;
        automatic queue_views_t old_view = views();
        automatic queue_views_t new_view;
        automatic caller_t request = caller.request;
        if (!observation.reset_n) begin
            foreach (occupied[qid]) begin
                read_position[qid] = 0;
                write_position[qid] = 0;
                occupied[qid] = 0;
            end
            foreach (remaining[id]) remaining[id] = 0;
        end else begin
            batch.present = 1;
            batch.epoch = observation.epoch;
            retire(request, batch, remaining);
            batch.admission[0] = request.admission;
            batch.abort_mark[request.abort_mark.owner.frame.source] = request.abort_mark;
            if (request.admission.present)
                remaining[request.admission.desc] = int'(request.admission.requested);
            for (int lane = 0; lane < N_TX; lane++) begin
                automatic int qid = int'(request.selected[lane].qid);
                if (request.selected[lane].valid && occupied[qid] != 0) begin
                    automatic publication_t head = entries[qid][read_position[qid]];
                    batch.dispatch[lane] = {1'b1, head.owner, head.length};
                    read_position[qid] = (read_position[qid] + 1) % N_DESC;
                    occupied[qid]--;
                end
            end
            batch.publication = request.publication;
            if (request.publication.present) begin
                automatic int qid = int'(request.publication.owner.qid);
                entries[qid][write_position[qid]] = request.publication;
                write_position[qid] = (write_position[qid] + 1) % N_DESC;
                occupied[qid]++;
            end
        end
        new_view = views();
        if (observation.reset_n) begin
            if (caller.poison_absent) poison(batch, new_view);
            corrupt(caller.fault, request, old_view, batch, new_view);
        end
        observation.batch <= batch;
        observation.views <= new_view;
    end
endmodule
