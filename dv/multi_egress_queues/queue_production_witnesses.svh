    task metadata_toggle_witness();
        for (int lane = 0; lane < N_TX; lane++) begin
            int qid = lane * N_CLASS;
            append_packet(qid, 0);
            for (int id = 1; id <= 2; id++) begin
                caller_t request = '0;
                if (id == 1)
                    grant(request, id, qid, MAX_FRAME_BYTES, 0, '1, 0, N_CELL-1);
                else
                    grant(request, id, qid, 60, 0, '0);
                step(request);
                request = '0;
                request.publication = ledger[id].publication;
                step(request);
            end
            drain();
        end
    endtask

    task depth_toggle_witness();
        // Queue zero reaches full depth in full_witness.
        for (int qid = 1; qid < N_Q; qid++) begin
            for (int id = 0; id < N_DESC; id++) append_packet(qid, id);
            drain();
        end
    endtask

    task tx_slot_witness();
        caller_t request = '0;
        bit illegal_early = $test$plusargs("QUEUE_TX_SLOT_EARLY");

        reset_epoch();
        append_packet(0, 0, 0, 129);
        append_packet(1, 1, 0, 60);
        set_selection(request, 0);
        step(request);
        request = '0;
        retire(request, 0);
        if (illegal_early) set_selection(request, 1);
        // The accepted cell-last on this edge leaves nine beats afterwards.
        // It cannot change the old count of seventeen before this edge.
        step(request, LEGAL, illegal_early ? TX_SLOT : LEGAL);
        if (!illegal_early) begin
            request = '0;
            set_selection(request, 1);
            step(request);
            drain();

            // Exactly sixteen old beats also permit a successor immediately.
            reset_epoch();
            append_packet(0, 0, 0, 128);
            append_packet(1, 1, 0, 60);
            request = '0;
            set_selection(request, 0);
            step(request);
            request = '0;
            set_selection(request, 1);
            step(request);
            drain();
        end
    endtask

    task mutation_witness();
        caller_t request = '0;
        string kind;
        bit neighbor = $test$plusargs("QUEUE_LEGAL_NEIGHBOR");
        bit baseline = $test$plusargs("QUEUE_MUTATION_BASELINE");
        int id;
        int trigger;
        detector_t intended;
        if (!$value$plusargs("QUEUE_RTL_MUTATION=%s", kind))
            $fatal(1, "QUEUE_MUTATION missing mutation name");
        reset_epoch();
        case (kind)
            "bypass": begin
                stage(id, 0);
                request.publication = ledger[id].publication;
                if (!neighbor) set_selection(request, 0);
                trigger = 0;
                intended = BYPASS;
            end
            "refill": begin
                append_packet(0);
                if (!neighbor) append_packet(0);
                set_selection(request, 0);
                trigger = 1;
                intended = WRONG_SUCCESSOR;
            end
            "lane": begin
                int lane = neighbor ? N_TX - 2 : N_TX - 1;
                append_packet(lane * N_CLASS);
                set_selection(request, lane * N_CLASS);
                trigger = 2;
                intended = DROPPED_HIGH_LANE;
            end
            default: $fatal(1, "QUEUE_MUTATION invalid mutation name %s", kind);
        endcase
        step(request, LEGAL, neighbor || baseline ? LEGAL : intended);
        if (scoreboard.legal_trigger[trigger] != !neighbor)
            $fatal(1, "QUEUE_MUTATION unexpected trigger state for %s", kind);
        if (neighbor || baseline) drain();
        $display("QUEUE_MUTATION %s trigger=%0b detector=%s", kind,
                 !neighbor, scoreboard.last_detector.name());
    endtask
