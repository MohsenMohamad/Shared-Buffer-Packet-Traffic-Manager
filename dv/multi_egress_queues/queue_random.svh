    task random_campaign(int unsigned seed);
        int legal_metadata[6] = '{0, 2, 3, 4, 5, 6};
        int unsigned first_active;
        random_state = seed;
        reset_epoch();
        first_active = scoreboard.active_edges;
        for (int edge_index = 0; edge_index < 12000; edge_index++) begin
            caller_t request = '0;
            int available = free_id(int'(random_word() % N_DESC));
            int staged = find_phase(RECEIVING, int'(random_word() % N_DESC));
            int aborting = find_phase(ABORTING);
            int length = MIN_FRAME_BYTES + int'(random_word() % (MAX_FRAME_BYTES-MIN_FRAME_BYTES+1));
            int qid = int'(random_word() % N_Q);
            if (edge_index != 0 && edge_index % 431 == 0) reset_epoch();
            else begin
                if (staged >= 0 && (random_word() % 8) != 0)
                    request.publication = ledger[staged].publication;
                if (available >= 0 && total_credit() + (length + 63)/64 <= N_CELL &&
                    (random_word() % 8) < 6) begin
                    grant(request, available, qid, length, legal_metadata[random_word() % 6],
                          16'hcc55, int'(random_word() % N_RX));
                    if ((random_word() % 11) == 0)
                        request.abort_mark = {1'b1, ledger[available].publication.owner,
                                              ledger[available].publication.cells};
                end
                if (aborting >= 0 && (random_word() % 4) == 0)
                    request.cleanup = {1'b1, ledger[aborting].publication.owner, 1'b1,
                                       cell_count_t'(ledger[aborting].credit)};
                for (int lane = 0; lane < N_TX; lane++) begin
                    if ((random_word() % 4) != 0) retire(request, lane);
                    if (tx_slots(lane) < TX_FRAME_SLOTS && (random_word() % 4) != 0)
                        set_selection(request, lane*N_CLASS + int'(random_word() % N_CLASS));
                end
                step(request, LEGAL, LEGAL, 1, (random_word() % 2) == 0);
            end
            if (scoreboard.active_edges - first_active >= 2048) break;
        end
        if (scoreboard.active_edges - first_active < 2048)
            $fatal(1, "QUEUE_ACTIVITY_FLOOR seed=%0d edges=%0d", seed,
                   scoreboard.active_edges - first_active);
        $display("QUEUE_ACTIVE seed=%0d edges=%0d", seed, scoreboard.active_edges - first_active);
        drain();
    endtask
