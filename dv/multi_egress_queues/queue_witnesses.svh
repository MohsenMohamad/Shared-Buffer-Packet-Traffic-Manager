    task exchange_witness(int old_depth, detector_t fault = LEGAL);
        caller_t request = '0;
        int staged;
        reset_epoch();
        for (int entry = 0; entry < old_depth; entry++)
            append_packet(0, -1, 2 + entry, 60 + entry);
        stage(staged, 0, -1, 5, 65);
        request.publication = ledger[staged].publication;
        set_selection(request, 0);
        step(request, fault, fault, 1, 1);
        if (fault == LEGAL) drain();
    endtask

    task pop_only_neighbor();
        caller_t request = '0;
        append_packet(0);
        set_selection(request, 0);
        step(request);
        drain();
    endtask

    task lane_witness(int mask, int publication_depth = -1, bit same_qid = 0,
                      detector_t fault = LEGAL);
        caller_t request = '0;
        int target = 0;
        int staged;
        if (same_qid) begin
            for (int lane = 0; lane < N_TX; lane++) begin
                if ((mask & (1 << lane)) != 0) begin
                    target = lane * N_CLASS;
                    break;
                end
            end
        end
        for (int entry = 0; entry < publication_depth; entry++) append_packet(target);
        for (int lane = 0; lane < N_TX; lane++) begin
            int qid = lane * N_CLASS;
            if ((mask & (1 << lane)) == 0) continue;
            if (!(same_qid && qid == target)) begin
                qid++;
                append_packet(qid);
            end
            set_selection(request, qid);
        end
        if (publication_depth >= 0) begin
            stage(staged, target, -1, 6);
            request.publication = ledger[staged].publication;
        end
        step(request, fault, fault, 1, 1);
        if (fault == LEGAL) drain();
    endtask

    task epoch_witness(detector_t fault = LEGAL);
        int ids[3] = '{0, 1, N_DESC-1};
        caller_t request;
        int staged;
        reset_epoch();
        foreach (ids[index]) append_packet(index, ids[index], 3);
        drain();
        foreach (ids[index]) append_packet(index, ids[index], 3);
        reset_epoch();
        foreach (ids[index]) begin
            request = '0;
            stage(staged, index, ids[index], 4, 65);
            request.publication = ledger[staged].publication;
            step(request, fault, fault, 1, 1);
            if (fault != LEGAL) return;
        end
        drain();
    endtask

    task full_witness();
        caller_t request = '0;
        int spare;
        for (int id = 0; id < N_DESC-1; id++) append_packet(0, id);
        stage(spare, 0, N_DESC-1, 5);
        request.publication = ledger[spare].publication;
        set_selection(request, 0);
        step(request);
        if (free_id() != -1 || total_credit() != N_DESC)
            $fatal(1, "QUEUE_NEAR_FULL publication owner or dispatch credit was lost");
        drain();
        for (int id = 0; id < N_DESC; id++) append_packet(0, id);
        if (free_id() != -1) $fatal(1, "QUEUE_SATURATION unexpected spare");
        request = '0;
        set_selection(request, 0);
        step(request);
        if (free_id() != -1) $fatal(1, "QUEUE_SATURATION dispatch made ID available");
        drain();
        append_packet(0, 0, 6);
        append_packet(N_Q-1, N_DESC-1, 0);
        drain();
    endtask

    task cleanup_witness();
        caller_t request = '0;
        grant(request, 0, N_Q-1, 65, 3);
        request.abort_mark = {1'b1, ledger[0].publication.owner, ledger[0].publication.cells};
        step(request);
        request = '0;
        request.cleanup = {1'b1, ledger[0].publication.owner, 1'b1, cell_count_t'(2)};
        stage_cleanup_neighbor(request);
        append_packet(N_Q-1, 0, 2);
        drain();
    endtask

    task stage_cleanup_neighbor(caller_t request);
        // An unrelated free descriptor may be granted with cleanup. ID zero
        // is still owned at the start of this edge.
        grant(request, 1, 1, 60, 0);
        step(request);
    endtask

    task return_witness(detector_t fault = LEGAL);
        caller_t request = '0;
        reset_epoch();
        append_packet(0, 0, 0, 65);
        set_selection(request, 0);
        step(request, fault, fault);
        if (fault != LEGAL) return;
        request = '0;
        retire(request, 0);
        step(request);
        if (ledger[0].phase != TRANSMITTING || ledger[0].credit != 1)
            $fatal(1, "QUEUE_PARTIAL_RETIRE lost descriptor ownership");
        drain();
        append_packet(0, 0, 4);
        drain();
    endtask

    task directed_campaign();
        exchange_witness(0);
        exchange_witness(1);
        pop_only_neighbor();
        exchange_witness(3);
        lane_witness((1 << N_TX)-1, 1, 1);
        lane_witness((1 << N_TX)-1, 0, 0);
        lane_witness(1 << (N_TX-1), 1, 0);
        full_witness();
`ifdef QUEUE_PRODUCTION
        metadata_toggle_witness();
        depth_toggle_witness();
`endif
        epoch_witness();
        cleanup_witness();
        return_witness();
        for (int qid = 0; qid < N_Q; qid++) begin
            append_packet(qid);
            drain();
        end
        for (int mask = 0; mask < (1 << N_TX); mask++) begin
            lane_witness(mask);
            for (int depth_class = 0; depth_class <= 2; depth_class++) begin
                lane_witness(mask, depth_class);
                if (mask != 0 && depth_class != 0) lane_witness(mask, depth_class, 1);
            end
        end
`ifdef QUEUE_COMPACT_PREPARATION
        identity_witness();
        if (!scoreboard.repeated_tag_binds) $fatal(1, "QUEUE_COVERAGE missing repeated-tag concurrent binds");
        $display("QUEUE_COMPACT_IDENTITY_COVERAGE repeated_tag_binds reject_capture abort_capture");
`endif
        if (!scoreboard.checked_coverage.complete()) $fatal(1, "QUEUE_COVERAGE incomplete");

        // Every below pair differs only in what the passive observation sees.
        exchange_witness(0);
        exchange_witness(0, BYPASS);
        exchange_witness(1);
        exchange_witness(1, LOST_EXCHANGE);
        exchange_witness(3);
        exchange_witness(3, WRONG_SUCCESSOR);
        reset_epoch();
        lane_witness((1 << N_TX)-1, 1, 1);
        lane_witness((1 << N_TX)-1, 1, 1, DROPPED_HIGH_LANE);
        epoch_witness();
        epoch_witness(STALE_METADATA);
        exchange_witness(1);
        exchange_witness(1, ACTIVE_DRIFT);
        return_witness();
        return_witness(LIFETIME);
        exchange_witness(0);
        exchange_witness(0, SAMPLE);
`ifdef QUEUE_COMPACT_PREPARATION
        compact_negatives();
`endif
        reset_epoch();
        drain();
    endtask
