    task identity_witness(detector_t fault = LEGAL);
        caller_t request = '0;
        int staged;
        reset_epoch();

        // Reject the first capture; the following admitted capture still has sequence 1.
        request.admission.present = 1;
        request.admission.result = REJECT;
        request.admission.qid_valid = 1;
        request.admission.metadata.length = 16'd59;
        request.admission.metadata.tag_value = 16'hcc55;
        step(request, fault, fault);
        if (fault != LEGAL) return;
        if (!scoreboard.ledger.rejected_capture) $fatal(1, "QUEUE_REJECT_CAPTURE missing");

        request = '0;
        grant(request, 0, 0, 65, 3);
        request.abort_mark = {1'b1, ledger[0].publication.owner, ledger[0].publication.cells};
        step(request);
        if (!scoreboard.ledger.aborted_capture ||
            scoreboard.ledger.owner[0].frame.identity.sequence_number != 1)
            $fatal(1, "QUEUE_ABORT_CAPTURE expected sequence 1 after rejected capture");
        request = '0;
        request.cleanup = {1'b1, ledger[0].publication.owner, 1'b1, cell_count_t'(2)};
        step(request);

        stage(staged, 0, 0, 4, 70);
        if (scoreboard.ledger.owner[0].frame.identity.sequence_number != 2)
            $fatal(1, "QUEUE_GRANT_CAPTURE expected sequence 2 after abort");
        request = '0;
        request.publication = ledger[staged].publication;
        step(request);
        append_packet((N_TX-1)*N_CLASS, N_DESC-1, 3, 64);
        request = '0;
        set_selection(request, 0);
        set_selection(request, (N_TX-1)*N_CLASS);
        step(request);
        drain();
    endtask

    task retirement_reuse_witness(detector_t fault = LEGAL);
        caller_t request = '0;
        reset_epoch();
        append_packet(0, 0);
        set_selection(request, 0);
        step(request);
        request = '0;
        grant(request, 1, 1, 60, 0);
        retire(request, 0);
        step(request, fault, fault == EARLY_REUSE ? ADMISSION : LEGAL);
        if (fault != LEGAL) return;
        append_packet(0, 0, 3);
        drain();
    endtask

    task cell_return_witness(detector_t fault = LEGAL);
        caller_t request = '0;
        reset_epoch();
        append_packet(0, 0, 0, 65);
        set_selection(request, 0);
        step(request);
        request = '0;
        retire(request, 0);
        step(request, fault, fault == MISSING_CELL_RETURN ? LIFETIME : LEGAL);
        if (fault == LEGAL) drain();
    endtask

    task lookahead_witness(int length, bit retire_first = 0, bit early = 0);
        caller_t request = '0;
        reset_epoch();
        append_packet(0, 0, 0, length);
        append_packet(1, 1);
        set_selection(request, 0);
        step(request);
        request = '0;
        if (retire_first) begin
            retire(request, 0);
            step(request);
            request = '0;
        end
        if (early) retire(request, 0);
        set_selection(request, 1);
        step(request, LEGAL, early ? TX_SLOT : LEGAL);
        if (!early) drain();
    endtask

    task compact_negatives();
        identity_witness();
        identity_witness(ADMISSION);
        reset_epoch();
        lane_witness((1 << N_TX)-1, 2, 1);
        lane_witness((1 << N_TX)-1, 2, 1, WRONG_SUCCESSOR);
        reset_epoch();
        lane_witness((1 << N_TX)-1);
        lane_witness((1 << N_TX)-1, -1, 0, WRONG_DESCRIPTOR);
        reset_epoch();
        lane_witness((1 << N_TX)-1);
        lane_witness((1 << N_TX)-1, -1, 0, WRONG_EGRESS);
        reset_epoch();
        lane_witness((1 << N_TX)-1);
        lane_witness((1 << N_TX)-1, -1, 0, BINDING_METADATA);
        exchange_witness(0);
        exchange_witness(0, PUBLICATION_COMMIT);
        exchange_witness(0);
        exchange_witness(0, NO_SAMPLE);
        exchange_witness(0);
        exchange_witness(0, DUPLICATE_SAMPLE);
        reset_epoch();
        step('0, LEGAL, LEGAL, 0);
        step('0, RESET_COMMIT, RESET_COMMIT, 0);
        cell_return_witness();
        cell_return_witness(MISSING_CELL_RETURN);
        retirement_reuse_witness();
        retirement_reuse_witness(EARLY_REUSE);
        lookahead_witness(128);
        lookahead_witness(136, 1);
        lookahead_witness(136, 0, 1);
    endtask
