// Pack only modeled caller actions here. Production queue ports are sampled separately.
    function automatic compact_publication_t compact_record(publication_t record);
        return {record.present, record.owner.qid, record.owner.desc,
                record.owner.frame.source, record.owner.tag_value, record.head,
                record.cells, record.length, record.original_ecn, record.mark_request};
    endfunction

    function automatic modeled_actions_t compact_caller_actions(caller_t request, edge_batch_t raw);
        modeled_actions_t modeled = '0;
        foreach (raw.egress_service[lane]) begin
            egress_service_t beat = raw.egress_service[lane];
            cell_return_t cell_return = raw.cell_return[lane];
            modeled.tx_accepted[lane] = {beat.present, beat.owner.desc, beat.address,
                                         beat.cell_last, beat.frame_last};
            modeled.cell_returned[lane] = {cell_return.present, cell_return.owner.desc,
                                           cell_return.address};
        end
        foreach (raw.descriptor_return[lane])
            modeled.desc_returned[lane] = {raw.descriptor_return[lane].present,
                                           raw.descriptor_return[lane].owner.desc};
        modeled.admission = {raw.admission[0].present, raw.admission[0].result,
                             raw.admission[0].frame.source, raw.admission[0].metadata,
                             raw.admission[0].qid_valid, raw.admission[0].qid,
                             raw.admission[0].desc, raw.admission[0].requested};
        modeled.capture = caller.capture;
        modeled.final_write = caller.final_write;
        modeled.abort_mark = {request.abort_mark.present, request.abort_mark.owner.frame.source,
                              request.abort_mark.owner.desc, request.abort_mark.reserved};
        modeled.cleanup = {request.cleanup.present && request.cleanup.done,
                           request.cleanup.owner.desc, request.cleanup.released};
        return modeled;
    endfunction

    function automatic void poison_compact(ref compact_commits_t sampled);
        if (!sampled.appended.present) sampled.appended = {1'b0, {(PUB_BITS-1){1'b1}}};
        foreach (sampled.dispatches[lane]) begin
            if (!sampled.dispatches[lane].present) begin
                sampled.dispatches[lane].qid = '1;
                sampled.dispatches[lane].desc = '1;
            end
            if (!sampled.bindings[lane].present) begin
                sampled.bindings[lane].qid = '1;
                sampled.bindings[lane].desc = '1;
                sampled.bindings[lane].metadata = '1;
            end
        end
        foreach (sampled.settled.heads[qid])
            if (!sampled.settled.heads[qid].present) begin
                sampled.settled.heads[qid].desc = '1;
                sampled.settled.heads[qid].metadata = '1;
            end
    endfunction

    localparam int PUB_BITS = $bits(compact_publication_t);

    function automatic void corrupt_compact(detector_t fault, compact_views_t old_view,
                                           ref compact_commits_t sampled,
                                           ref modeled_actions_t modeled);
        qid_t qid = sampled.appended.qid;
        compact_binding_t low_binding = sampled.bindings[0];
        compact_binding_t high_binding = sampled.bindings[N_TX-1];
        compact_dispatch_t low_pop = sampled.dispatches[0];
        case (fault)
            BYPASS: sampled.dispatches[lane_of(qid)] = {1'b1, qid, sampled.appended.desc};
            LOST_EXCHANGE: begin
                sampled.settled.active[qid] = 0;
                sampled.settled.depth[qid] = 0;
                sampled.settled.heads[qid] = '0;
            end
            WRONG_SUCCESSOR: begin
                // The old head was valid and shared the correct successor's tag.
                sampled.settled.heads[qid] = old_view.heads[qid];
            end
            DROPPED_HIGH_LANE: sampled.dispatches[N_TX-1].present = 0;
            STALE_METADATA: begin
                sampled.settled.heads[qid].metadata.original_ecn = 2'b01;
                sampled.settled.heads[qid].metadata.mark_request = 1;
            end
            ACTIVE_DRIFT: sampled.settled.active[N_Q-1] = !sampled.settled.active[N_Q-1];
            SAMPLE: sampled.commit_cycle++;
            NO_SAMPLE: sampled.valid = 0;
            DUPLICATE_SAMPLE: sampled.commit_cycle--;
            LIFETIME: modeled.desc_returned[0] = {1'b1, sampled.dispatches[0].desc};
            WRONG_DESCRIPTOR: begin
                sampled.dispatches[0].desc = high_binding.desc;
                sampled.bindings[0].desc = high_binding.desc;
                sampled.bindings[0].metadata = high_binding.metadata;
            end
            WRONG_EGRESS: begin
                sampled.dispatches[0] = sampled.dispatches[N_TX-1];
                sampled.bindings[0] = high_binding;
                sampled.dispatches[N_TX-1] = low_pop;
                sampled.bindings[N_TX-1] = low_binding;
            end
            BINDING_METADATA: sampled.bindings[0].metadata.length ^= 16'h0001;
            PUBLICATION_COMMIT: sampled.appended.present = !sampled.appended.present;
            ADMISSION: modeled.admission.result = 2'd2;
            EARLY_REUSE: modeled.admission.desc = modeled.desc_returned[0].desc;
            MISSING_CELL_RETURN: modeled.cell_returned[0].present = 0;
            default: ;
        endcase
    endfunction
