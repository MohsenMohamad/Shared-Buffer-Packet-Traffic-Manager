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

    function automatic void retire(caller_t request, ref edge_batch_t batch);
        for (int lane = 0; lane < N_TX; lane++) begin
            cell_return_t cell_return = request.tx_retire[lane];
            int id = int'(cell_return.owner.desc);
            if (!cell_return.present) continue;
            remaining[id]--;
            batch.cell_return[lane] = cell_return;
            batch.egress_service[lane] = {1'b1, cell_return.owner, cell_return.address,
                                         1'b1, remaining[id] == 0};
            if (remaining[id] == 0) batch.descriptor_return[lane] = {1'b1, cell_return.owner};
        end
        batch.cleanup = request.cleanup;
        if (request.cleanup.present && request.cleanup.done) begin
            batch.descriptor_return[N_TX] = {1'b1, request.cleanup.owner};
            remaining[request.cleanup.owner.desc] = 0;
        end
    endfunction

    function automatic void poison(ref edge_batch_t batch, ref queue_views_t view);
        if (!batch.publication.present) begin
            batch.publication = '1;
            batch.publication.present = 0;
        end
        for (int lane = 0; lane < N_TX; lane++) begin
            if (!batch.dispatch[lane].present) begin
                batch.dispatch[lane] = '1;
                batch.dispatch[lane].present = 0;
            end
        end
        for (int qid = 0; qid < N_Q; qid++) begin
            if (!view.queue_state[qid].head.present) begin
                view.queue_state[qid].head = '1;
                view.queue_state[qid].head.present = 0;
            end
        end
    endfunction

    function automatic void corrupt(detector_t fault, caller_t request, queue_views_t old_view,
                                    ref edge_batch_t batch, ref queue_views_t new_view);
        automatic int qid = int'(request.publication.owner.qid);
        int lane = lane_of(request.publication.owner.qid);
        case (fault)
            BYPASS: batch.dispatch[lane] = {1'b1, request.publication.owner,
                                             request.publication.length};
            LOST_EXCHANGE: begin
                new_view.active[qid] = 0;
                new_view.queue_state[qid] = '0;
            end
            WRONG_SUCCESSOR: new_view.queue_state[qid].head = old_view.queue_state[qid].head;
            DROPPED_HIGH_LANE: batch.dispatch[N_TX-1].present = 0;
            STALE_METADATA: begin
                new_view.queue_state[qid].head.original_ecn = 2'b01;
                new_view.queue_state[qid].head.mark_request = 1;
            end
            ACTIVE_DRIFT: new_view.active[N_Q-1] = !new_view.active[N_Q-1];
            SAMPLE: batch.epoch = batch.epoch - 1;
            LIFETIME: begin
                batch.descriptor_return[0].present = 1;
                batch.descriptor_return[0].owner = batch.dispatch[0].owner;
            end
            default: ;
        endcase
    endfunction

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
            retire(request, batch);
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
