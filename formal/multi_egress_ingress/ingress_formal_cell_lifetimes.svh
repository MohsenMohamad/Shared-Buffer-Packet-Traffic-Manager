    if (CHECK_GROUP inside {153, 154, 155}) begin : g_cell_lifetimes
        cell_id_t [1:0] address;
        logic [1:0] assigned, born, returned;
        desc_id_t [1:0] descriptor;
        cell_count_t [1:0] ordinal;
        assign address[0] = link_witness;
        assign address[1] = adjacent_witness;

        wire [N_CELL-1:0] free_bits = dut.pooled.pools.cells.free_bits;
        wire rx_id_t writer = dut.rx.write_grant.ingress;
        logic [N_RX-1:0] takes;
        logic [N_RX-1:0] noninitial;
        cell_count_t [N_RX-1:0] written_ordinal;
        cell_id_t [N_RX-1:0] old_tail;
        for (genvar p = 0; p < N_RX; p++) begin : g_writer
            `define TM20_CELL_LANE dut.rx.g_ingress[p].lane
            assign takes[p] = `TM20_CELL_LANE.write_take;
            assign written_ordinal[p] = `TM20_CELL_LANE.staged_head.position;
            assign noninitial[p] = written_ordinal[p] != 0;
            assign old_tail[p] = `TM20_CELL_LANE.chain_q.tail;
            `undef TM20_CELL_LANE
        end

        for (genvar i = 0; i < 2; i++) begin : g_address
            logic [N_TX:0] return_lanes;
            for (genvar lane = 0; lane <= N_TX; lane++) begin : g_return
                assign return_lanes[lane] = dut.pooled.pools.cell_present[lane] &&
                    dut.pooled.pools.return_cell[lane] == address[i];
            end
            assign born[i] = ram_write.enable && ram_write.address == address[i];
            assign returned[i] = dut.pooled.pools.ready && (|return_lanes);

            // A reset or a physical return ends the observed lifetime.
            // Metadata in an inactive record has no meaning. No epoch number
            // is needed to distinguish two successive writes at an address.
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    assigned[i] <= 0;
                else if (returned[i])
                    assigned[i] <= 0;
                else if (born[i])
                    assigned[i] <= 1;
            end
            always @(posedge clk) if (born[i]) begin
                descriptor[i] <= staged_desc[writer];
                ordinal[i] <= written_ordinal[writer];
            end

            if (CHECK_GROUP == 153) begin : g_event_correspondence
                always @(posedge clk) if (history && rst_n) begin
                    a_observed_assignment_matches_bitmap: assert (assigned[i] == !free_bits[address[i]]);
                    a_physical_write_consumes_old_free_address: assert (!born[i] || !assigned[i]);
                end
            end
        end

        // Group 122 guarantees that the old tail names the last accepted
        // write for the selected staged prefix. Predict the link from the
        // accepted data write and that old tail, independently of link RAM.
        wire expects_append = ram_write.enable && takes[writer] && noninitial[writer];
        wire writes_predecessor_link = expects_append && old_tail[writer] == address[0];
        wire writes_pair = writes_predecessor_link && born[1] && address[0] != address[1];
        wire joins_live_ordinal = assigned[0] && descriptor[0] == staged_desc[writer] &&
            int'(ordinal[0]) + 1 == int'(written_ordinal[writer]);
        wire cell_append_t append = dut.pooled.system.link_append;
        wire cell_lookup_t tx_lookup = dut.pooled.system.tx_lookup;
        wire cell_lookup_t cleanup_lookup = dut.pooled.system.abort_lookup;
        logic pair_live;

        // A stored link becomes a current-generation edge at its accepted
        // successor write. Endpoint reuse or a different append ends this
        // observation. The joint proof must discharge source attribution
        // at append and rule out replacement while a lookup still needs it.
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                pair_live <= 0;
            else if ((|returned) || born[0])
                pair_live <= 0;
            else if (writes_predecessor_link || born[1])
                pair_live <= writes_pair && joins_live_ordinal;
        end

        always @(posedge clk) if (history && rst_n) begin
            a_write_appends_from_expected_prefix_tail: assert (
                append.enable == expects_append && (!expects_append ||
                {append.predecessor, append.successor} == {old_tail[writer], ram_write.address}));
            if (CHECK_GROUP == 153) begin
                a_one_physical_writer_matches_acceptance: assert (
                    ram_write.enable == dut.write_accept && $countones(takes) == int'(ram_write.enable) &&
                    (!ram_write.enable || (takes[writer] && ram_write.address == dut.write_id)));
                a_pair_is_current_adjacent_assignment: assert (!pair_live || ((&assigned) &&
                    descriptor[0] == descriptor[1] && int'(ordinal[1]) == int'(ordinal[0]) + 1));
            end
            a_pair_link_reads_accepted_successor: assert (!pair_live ||
                (dut.pooled.system.links.successors[address[0]] == address[1] &&
                 (!tx_lookup.enable || tx_lookup.address != address[0] ||
                     dut.pooled.system.tx_next == address[1]) &&
                 (!cleanup_lookup.enable || cleanup_lookup.address != address[0] ||
                     dut.cleanup_next == address[1])));
            if (CHECK_GROUP == 155)
                c_pair_lookup_after_accepted_append: cover (pair_live &&
                    tx_lookup.enable && tx_lookup.address == address[0]);
        end
    end
