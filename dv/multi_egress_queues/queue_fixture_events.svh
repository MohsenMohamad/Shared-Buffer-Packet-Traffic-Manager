    function automatic void retire(caller_t request, ref edge_batch_t batch,
                                   ref int remaining[N_DESC]);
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

