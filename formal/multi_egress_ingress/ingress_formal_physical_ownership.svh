    // A plain reset case proves the base. The step case assumes only
    // stored-state relations on the arbitrary old edge and checks them
    // on the next edge. Transaction assertions are checked even at step zero.
    `define TM20_PHYSICAL_INVARIANT(label, predicate) \
        if (STEP && !history) assume (predicate); else label: assert (predicate);

    if (CHECK_GROUP inside {190, 191, 192, 193} && PROFILE == SMALL) begin : g_small_physical_ownership
        import tm_memory_tx_pkg::*;
        import tm_scheduler_pkg::*;
        localparam bit STEP = CHECK_GROUP == 190;
        localparam bit COMPOSITION = CHECK_GROUP inside {190, 191};
        logic [N_CELL-1:0] owned, linked;
        desc_id_t [N_CELL-1:0] owner;
        cell_count_t [N_CELL-1:0] ordinal;
        cell_id_t [N_CELL-1:0] following;
        logic [N_CELL-1:0] retired;
        cell_count_t [N_RX-1:0] write_ordinal, reclaimed;
        wire rx_id_t writer = dut.rx.write_grant.ingress;
        cell_count_t [N_DESC-1:0] retired_prefix, written_extent;
        cell_id_t [N_DESC-1:0] first_assignment;
        queue_metadata_t [N_DESC-1:0] published_metadata;
        qid_t [N_DESC-1:0] published_queue;
        logic [N_DESC-1:0] published_live;
        wire write_cell = ram_write.enable;
        logic [N_RX-1:0] receive_prefix;
        desc_id_t [N_RX-1:0] receive_desc, cleanup_descriptor;
        wire queued_completion = dut.rx.publication_valid_q;
        wire desc_id_t completed_desc = dut.rx.publication_q.desc;
        for (genvar d = 0; d < N_DESC; d++) begin : g_retired_prefix
            logic [N_RX-1:0] allocates;
            logic [N_TX:0] returns, descriptor_returns;
            logic [N_TX-1:0] first_live, next_live;
            logic [N_RX-1:0] clearing_prefix, cleanup_live;
            wire writing_this = write_cell && staged_desc[writer] == desc_id_t'(d);
            wire publishing_this = publication.present && publication.desc == desc_id_t'(d);
            wire final_waiting = queued_completion && completed_desc == desc_id_t'(d);
            wire free_desc_now = dut.pooled.pools.descriptors.free_bits[d];
            wire [N_CELL-1:0] current_generation;
            for (genvar a = 0; a < N_CELL; a++) begin : g_live_cell
                assign current_generation[a] = owned[a] && owner[a] == desc_id_t'(d);
            end
            for (genvar p = 0; p < N_TX; p++) begin : g_bound
                wire queue_binding_t first = dut.pooled.system.active_owner[p];
                wire queue_binding_t second = dut.pooled.system.next_owner[p];
                wire [31:0] packet_beats = (int'(first.metadata.length) + 7) / 8;
                wire [31:0] remaining_beats = int'(dut.pooled.system.remaining[p]);
                wire tm_scheduler_pkg::slot_index_t active_bank = dut.pooled.system.active_index[p];
                wire cell_count_t issued = active_bank == 0 ?
                    dut.pooled.system.controller.g_tx[p].reader.traversal[0].position :
                    dut.pooled.system.controller.g_tx[p].reader.traversal[1].position;
                assign first_live[p] = first.present && first.desc == desc_id_t'(d);
                assign next_live[p] = second.present && second.desc == desc_id_t'(d);
                always @(posedge clk) if (STEP && rst_n) begin
                    // Proven small descriptor FIFO and publication-to-bank
                    // cut: logical owner and generation metadata only.
                    assume (!first_live[p] || (published_live[d] &&
                        first.metadata == published_metadata[d] && first.qid == published_queue[d]));
                    assume (!next_live[p] || (published_live[d] &&
                        second.metadata == published_metadata[d] && second.qid == published_queue[d]));
                    if (first_live[p] && descriptor_returns[p]) begin
                        // Group 165 via the active serializer and legal
                        // publication shape: the terminal cell is last.
                        assume (int'(retired_prefix[d]) + 1 == first.metadata.cells && returns[p]);
                    end
                    // Groups 165 and 68 connect the old descriptor
                    // frontier to the accepted byte stream and reader issue.
                    if (first_live[p])
                        assume (remaining_beats > 0 && remaining_beats <= packet_beats &&
                            int'(retired_prefix[d]) == (packet_beats - remaining_beats) / (CELL_W / DATA_W) &&
                            issued >= retired_prefix[d]);
                    assume (!next_live[p] || retired_prefix[d] == 0);
                end
            end
            for (genvar p = 0; p < N_RX; p++) begin : g_rx_phase
                assign clearing_prefix[p] = receive_prefix[p] && receive_desc[p] == desc_id_t'(d);
                assign cleanup_live[p] = pending[p] && cleanup_descriptor[p] == desc_id_t'(d);
                always @(posedge clk) if (COMPOSITION && rst_n && initialized && cleanup_live[p])
                    `TM20_PHYSICAL_INVARIANT(a_cleanup_extent_equals_unreclaimed_suffix, 
                        int'(written_extent[d]) == int'(retired_prefix[d]) + int'(cleanup_remaining[p]))
            end
            for (genvar p = 0; p < N_RX; p++) begin : g_grant
                assign allocates[p] = dut.reserve_commit[p] && dut.grant_desc[p] == desc_id_t'(d);
            end
            for (genvar p = 0; p <= N_TX; p++) begin : g_return
                assign returns[p] = dut.pooled.pools.cell_present[p] &&
                    dut.pooled.pools.return_desc[p] == desc_id_t'(d);
                assign descriptor_returns[p] = dut.pooled.pools.desc_present[p] &&
                    dut.pooled.pools.return_desc[p] == desc_id_t'(d);
            end
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    retired_prefix[d] <= '0;
                else if ((|allocates) || (|descriptor_returns))
                    retired_prefix[d] <= '0;
                else if (|returns)
                    retired_prefix[d] <= retired_prefix[d] + 1'b1;
            end
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    published_live[d] <= 0;
                    written_extent[d] <= '0;
                end else begin
                    if (|descriptor_returns)
                        published_live[d] <= 0;
                    else if (publishing_this)
                        published_live[d] <= 1;

                    if ((|allocates) || (|descriptor_returns))
                        written_extent[d] <= '0;
                    else if (writing_this)
                        written_extent[d] <= write_ordinal[writer] + 1'b1;
                end
            end
            always @(posedge clk) begin
                if (writing_this && write_ordinal[writer] == 0)
                    first_assignment[d] <= ram_write.address;
                if (publishing_this) begin
                    published_metadata[d] <= publication.metadata;
                    published_queue[d] <= publication.qid;
                end
            end
            always @(posedge clk) if (COMPOSITION && rst_n && initialized) begin
                if (STEP) begin
                    // Small FP-DESC controls the descriptor phase and grant.
                    assume ($onehot0({first_live, next_live, cleanup_live, clearing_prefix}));
                    assume (!(|allocates) || !(|{first_live, next_live, cleanup_live, clearing_prefix,
                        descriptor_returns, returns, published_live[d], writing_this}));
                    assume (!(|{first_live, next_live, cleanup_live, clearing_prefix, published_live[d]}) ||
                        !dut.pooled.pools.descriptors.free_bits[d]);
                    assume (!writing_this || !(|{first_live, next_live, cleanup_live, returns, published_live[d], final_waiting}));
                    // Small FP-DESC and group 122 identify the one old RX
                    // descriptor supplying both an open chain and the write.
                    assume (!(writing_this && |clearing_prefix) || clearing_prefix[writer]);
                    assume (!publishing_this || !(|{first_live, next_live, cleanup_live, returns, published_live[d]}));
                    // Group 165 proves the descriptor starts at ordinal zero
                    // before every consumer which can retire cells, including
                    // time queued before a new active binding.
                    assume (free_desc_now || (|{first_live, cleanup_live}) || retired_prefix[d] == 0);

                end

                // The compact phase relation determines when a new first
                // write is legal and when a descriptor may lose its extent.
                // It is checked jointly with the address population.
                `TM20_PHYSICAL_INVARIANT(a_free_descriptor_has_no_physical_assignment, !free_desc_now ||
                    (current_generation == '0 && written_extent[d] == '0 && retired_prefix[d] == '0))
                `TM20_PHYSICAL_INVARIANT(a_physical_extent_stays_within_legal_frame,
                    int'(written_extent[d]) <= FRAME_CELLS)
                `TM20_PHYSICAL_INVARIANT(a_written_extent_stays_in_its_live_phase, written_extent[d] == 0 ||
                    (!free_desc_now && (final_waiting || published_live[d] || (|{cleanup_live, clearing_prefix}))))
                a_assignment_advances_the_current_extent: assert (!writing_this ||
                    (written_extent[d] == write_ordinal[writer] && int'(write_ordinal[writer]) < FRAME_CELLS));
                a_descriptor_return_retires_its_entire_prefix: assert (!(|descriptor_returns) ||
                    int'(written_extent[d]) == int'(retired_prefix[d]) + int'(|returns));
                `TM20_PHYSICAL_INVARIANT(a_live_prefix_has_exact_physical_population, 
                    $countones(current_generation) == int'(written_extent[d]) - int'(retired_prefix[d]))
                `TM20_PHYSICAL_INVARIANT(a_first_assignment_survives_until_ordinal_zero_retires, 
                    written_extent[d] == 0 || retired_prefix[d] != 0 ||
                    (current_generation[first_assignment[d]] && ordinal[first_assignment[d]] == 0))
                `TM20_PHYSICAL_INVARIANT(a_registered_finalization_keeps_written_chain, !final_waiting ||
                    (written_extent[d] != 0 && retired_prefix[d] == 0 &&
                     dut.rx.publication_q.metadata.first_cell == first_assignment[d] &&
                     dut.rx.publication_q.metadata.cells == written_extent[d]))
                `TM20_PHYSICAL_INVARIANT(a_publication_keeps_recorded_chain_identity, !published_live[d] ||
                    (published_metadata[d].first_cell == first_assignment[d] &&
                     published_metadata[d].cells == written_extent[d]))
                a_actual_publication_transfers_observed_chain: assert (!publishing_this ||
                    (written_extent[d] != 0 && retired_prefix[d] == 0 &&
                     publication.metadata.first_cell == first_assignment[d] &&
                     publication.metadata.cells == written_extent[d]));
            end
            // Group 105 has exclusive old descriptor roles. The small lane
            // frontier proof then identifies every actual retire ordinal.
            always @(posedge clk) if (STEP && rst_n)
                assume ($onehot0(returns));
        end
        wire cell_append_t append = dut.pooled.system.link_append;
        wire tx_issue_t issue = dut.pooled.system.issue;

        always_comb begin
            retired = '0;
            for (int p = 0; p <= N_TX; p++)
                if (dut.pooled.pools.cell_present[p])
                    retired[dut.pooled.pools.return_cell[p]] = 1;
        end
        for (genvar a = 0; a < N_CELL; a++) begin : g_cell
            wire write_here = ram_write.enable && ram_write.address == cell_id_t'(a);
            wire link_here = append.enable && append.predecessor == cell_id_t'(a);
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    owned[a] <= 0;
                    linked[a] <= 0;
                end else begin
                    if (retired[a])
                        owned[a] <= 0;
                    else if (write_here)
                        owned[a] <= 1;
                    if (retired[a] || write_here)
                        linked[a] <= 0;
                    else if (link_here)
                        linked[a] <= 1;
                end
            end
            always @(posedge clk) begin
                if (write_here) begin
                    owner[a] <= staged_desc[writer];
                    ordinal[a] <= write_ordinal[writer];
                end
                if (link_here)
                    following[a] <= ram_write.address;
            end
            always @(posedge clk) if (rst_n) begin
                `TM20_PHYSICAL_INVARIANT(a_current_assignment_is_still_in_the_unretired_suffix, !owned[a] ||
                    (ordinal[a] < written_extent[owner[a]] && ordinal[a] >= retired_prefix[owner[a]]))
                // A nonterminal unretired ordinal must have its current
                // successor, not merely match the RAM when a link happens
                // to have been observed in the arbitrary old state.
                `TM20_PHYSICAL_INVARIANT(a_every_needed_successor_is_installed,
                    linked[a] == (owned[a] && int'(ordinal[a]) + 1 < int'(written_extent[owner[a]])))
                `TM20_PHYSICAL_INVARIANT(a_current_link_has_current_adjacent_pair, !linked[a] ||
                    (owned[a] && owned[following[a]] && owner[a] == owner[following[a]] &&
                     int'(ordinal[a])+1 == int'(ordinal[following[a]]) &&
                     dut.pooled.system.links.successors[a] == following[a]))
            end
        end

        // Exactly one physical address may hold a given unretired ordinal.
        // This couples the occupancy and adjacency relations without imposing
        // numerical order on any address.
        for (genvar a = 0; a < N_CELL; a++) begin : g_assignment_uniqueness
            for (genvar b = 0; b < a; b++) begin : g_pair
                always @(posedge clk) if (COMPOSITION && rst_n && initialized && owned[a] && owned[b])
                    `TM20_PHYSICAL_INVARIANT(a_two_owned_addresses_have_distinct_assignments, 
                        {owner[a], ordinal[a]} != {owner[b], ordinal[b]})
            end
        end

        function automatic logic identifies_cell(cell_id_t address, desc_id_t descriptor, cell_count_t index);
            return owned[address] && owner[address] == descriptor && ordinal[address] == index;
        endfunction

        for (genvar p = 0; p < N_RX; p++) begin : g_rx
            `define TM20_JOINT_LANE dut.rx.g_ingress[p].lane
            wire opens = `TM20_JOINT_LANE.chain_q.present;
            wire status_slot_t context_slot = `TM20_JOINT_LANE.chain_q.slot;
            wire desc_id_t context_desc = `TM20_JOINT_LANE.owner[context_slot].desc;
            wire cell_id_t prefix_first = `TM20_JOINT_LANE.chain_q.head;
            wire cell_id_t prefix_tail = `TM20_JOINT_LANE.chain_q.tail;
            assign receive_prefix[p] = opens;
            assign receive_desc[p] = context_desc;
            assign cleanup_descriptor[p] = `TM20_JOINT_LANE.cleanup_q.owner.desc;
            wire cell_count_t prefix_count = `TM20_JOINT_LANE.chain_q.assigned;
            assign write_ordinal[p] = `TM20_JOINT_LANE.staged_head.position;
            wire local_reclaim = `TM20_JOINT_LANE.cleanup_take && cleanup_remaining[p] != 0;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    reclaimed[p] <= '0;
                else if (mark[p])
                    reclaimed[p] <= '0;
                else if (local_reclaim)
                    reclaimed[p] <= reclaimed[p] + 1'b1;
            end

            always @(posedge clk) if (COMPOSITION && rst_n && initialized) begin
                if (STEP) begin
                    // Stage ordinal and live unready status bounds already
                    // established independently in groups 10, 60 and 122.
                    assume (int'(`TM20_JOINT_LANE.status_count_q) <= RX_DISPOSITION_DEPTH);
                    assume (!opens || (int'(prefix_count) inside {[1:FRAME_CELLS]} &&
                        int'(status_slot_t'(context_slot - `TM20_JOINT_LANE.status_head_q)) <
                            int'(`TM20_JOINT_LANE.status_count_q) &&
                        !`TM20_JOINT_LANE.status_ready_q[context_slot] &&
                        (!`TM20_JOINT_LANE.owner_insert || `TM20_JOINT_LANE.status_tail_q != context_slot)));
                    // Groups 50 and 122 relate every valid staged head
                    // to its legal ordinal and exact old prefix.
                    assume (!`TM20_JOINT_LANE.write_take ||
                        (int'(write_ordinal[p]) < FRAME_CELLS &&
                            write_ordinal[p] == (opens ? prefix_count : '0) &&
                            (!opens || context_desc == staged_desc[p])));
                end
                `TM20_PHYSICAL_INVARIANT(a_open_rx_prefix_is_the_accepted_descriptor_history, !opens ||
                    (written_extent[context_desc] == prefix_count &&
                     first_assignment[context_desc] == prefix_first && retired_prefix[context_desc] == 0))
                `TM20_PHYSICAL_INVARIANT(a_open_rx_endpoints_are_current, !opens ||
                    (identifies_cell(prefix_first, context_desc, 0) &&
                     identifies_cell(prefix_tail, context_desc, prefix_count-1'b1)))
                if (STEP && pending[p])
                    assume (retired_prefix[`TM20_JOINT_LANE.cleanup_q.owner.desc] == reclaimed[p]);
                `TM20_PHYSICAL_INVARIANT(a_cleanup_frontier_names_current_generation, !pending[p] || cleanup_remaining[p] == 0 ||
                    (identifies_cell(cleanup_head[p], `TM20_JOINT_LANE.cleanup_q.owner.desc, reclaimed[p]) &&
                    (cleanup_remaining[p] == 1 || linked[cleanup_head[p]])))
            end
            `undef TM20_JOINT_LANE
        end

        for (genvar p = 0; p < N_TX; p++) begin : g_tx
            `define TM20_JOINT_TX dut.pooled.system.controller.g_tx[p]
            wire slot_index_t bank = dut.pooled.system.active_index[p];
            wire queue_binding_t [1:0] phase = {dut.pooled.system.next_owner[p],dut.pooled.system.active_owner[p]};
            for (genvar role = 0; role < 2; role++) begin : g_extent
                // Groups 131 and 68 transport valid publication shape
                // through the already-qualified small FIFO and ordered bind.
                always @(posedge clk) if (STEP && rst_n && phase[role].present)
                    assume (legal_published_shape(int'(phase[role].metadata.length), phase[role].metadata.cells));
            end
            for (genvar q = 0; q < p; q++) begin : g_other_port
                wire queue_binding_t [1:0] other = {dut.pooled.system.next_owner[q],dut.pooled.system.active_owner[q]};
                for (genvar a = 0; a < 2; a++) begin : g_phase
                    for (genvar b = 0; b < 2; b++) begin : g_other_phase
                        // The established small ownership partition gives
                        // distinct active and successor descriptor lifetimes.
                        always @(posedge clk) if (STEP && rst_n && phase[a].present && other[b].present)
                            assume (phase[a].desc != other[b].desc);
                    end
                end
            end
            for (genvar s = 0; s < FRAME_SLOTS; s++) begin : g_pointer
                wire queue_binding_t frame = bank == slot_index_t'(s) ?
                    dut.pooled.system.active_owner[p] : dut.pooled.system.next_owner[p];
                wire cell_id_t address = `TM20_JOINT_TX.reader.traversal[s].address;
                wire cell_count_t index = `TM20_JOINT_TX.reader.traversal[s].position;
                always @(posedge clk) if (COMPOSITION && rst_n && frame.present && index < frame.metadata.cells)
                    `TM20_PHYSICAL_INVARIANT(a_reader_frontier_names_current_generation, 
                        identifies_cell(address, frame.desc, index) &&
                        (index+1'b1 == frame.metadata.cells || linked[address]))
            end
            for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_slot
                wire tx_cell_t reference = `TM20_JOINT_TX.slots.cell_ref[s];
                wire queue_binding_t first = dut.pooled.system.active_owner[p];
                wire queue_binding_t second = dut.pooled.system.next_owner[p];
                always @(posedge clk) if (COMPOSITION && rst_n && `TM20_JOINT_TX.slots.state[s] != FREE) begin
                    // Actual ordered slot attribution and live frame shapes
                    // (68), discharged by small descriptor/queue ownership.
                    if (STEP) assume ((first.present && reference.desc == first.desc &&
                        reference.position < `TM20_JOINT_TX.reader.traversal[bank].position &&
                        reference.position < first.metadata.cells) ||
                        (second.present && reference.desc == second.desc &&
                        reference.position < `TM20_JOINT_TX.reader.traversal[~bank].position &&
                        reference.position < second.metadata.cells));
                    `TM20_PHYSICAL_INVARIANT(a_buffer_slot_names_current_generation, 
                        identifies_cell(reference.address, reference.desc, reference.position))
                end
                for (genvar k = 0; k < s; k++) begin : g_preceding
                    wire tx_cell_t other = `TM20_JOINT_TX.slots.cell_ref[k];
                    always @(posedge clk) if (STEP && rst_n &&
                        `TM20_JOINT_TX.slots.state[s] != FREE && `TM20_JOINT_TX.slots.state[k] != FREE)
                        assume ({other.desc, other.position} != {reference.desc, reference.position});
                end
            end
            wire tx_cell_t head = `TM20_JOINT_TX.head_cell;
            wire queue_binding_t active_frame = dut.pooled.system.active_owner[p];
            // The qualified old TX slot ring maps each operation to one
            // slot (68, 92). An accepted return always uses the buffered
            // head, not an OR of multiple stale stored references.
            always @(posedge clk) if (STEP && rst_n) begin
                assume ($onehot(`TM20_JOINT_TX.slots.consume) && $onehot(`TM20_JOINT_TX.slots.insert));
                for (int s = 0; s < DATA_SLOTS; s++)
                    assume (!dut.pooled.pools.cell_present[p] || !`TM20_JOINT_TX.slots.consume[s] ||
                        `TM20_JOINT_TX.slots.state[s] == BUFFERED);
            end
            always @(posedge clk) if (STEP && rst_n && dut.pooled.pools.cell_present[p]) begin
                assume (active_frame.present && active_frame.desc == dut.pooled.pools.return_desc[p] &&
                    head.desc == active_frame.desc && head.position == retired_prefix[active_frame.desc]);
            end
            `undef TM20_JOINT_TX
        end

        always @(posedge clk) if (COMPOSITION && rst_n && initialized) begin
            `TM20_PHYSICAL_INVARIANT(a_allocated_cells_match_old_bitmap, owned == ~dut.pooled.pools.cells.free_bits)
            a_assignment_consumes_an_old_free_cell: assert (!write_cell || !owned[ram_write.address]);
            if (CHECK_GROUP == 191)
                c_reset_reaches_empty_initialized_pool: cover (history && owned == '0 && (&dut.pooled.pools.cells.free_bits));
            a_append_predecessor_has_expected_generation: assert (!append.enable ||
                (write_ordinal[writer] != 0 && identifies_cell(append.predecessor, staged_desc[writer],
                    write_ordinal[writer]-1'b1) && !linked[append.predecessor]));
            a_publication_head_names_current_generation: assert (!publication.present ||
                (identifies_cell(publication.metadata.first_cell, publication.desc, 0) &&
                 (publication.metadata.cells == 1 || linked[publication.metadata.first_cell])));
            a_read_issue_names_current_generation: assert (!issue.enable ||
                identifies_cell(issue.cell_ref.address, issue.cell_ref.desc, issue.cell_ref.position));
        end
        for (genvar p = 0; p <= N_TX; p++) begin : g_return
            wire cell_id_t addr = dut.pooled.pools.return_cell[p];
            always @(posedge clk) if (rst_n && initialized && dut.pooled.pools.cell_present[p])
                a_return_names_current_generation: assert (identifies_cell(addr, dut.pooled.pools.return_desc[p],
                    retired_prefix[dut.pooled.pools.return_desc[p]]));
            if (CHECK_GROUP == 193 && p == 0) begin : g_terminal_neighbor
                always @(posedge clk) if (history && rst_n && initialized)
                    c_neighbor_returns_its_single_live_assignment: cover (dut.pooled.pools.cell_present[p] &&
                        dut.pooled.tx_final[p] && identifies_cell(addr, dut.pooled.pools.return_desc[p], 0));
            end
            for (genvar q = 0; q < p; q++) begin : g_other
                always @(posedge clk) if (COMPOSITION && rst_n && initialized && dut.pooled.pools.cell_present[p])
                    a_return_addresses_are_distinct: assert (!dut.pooled.pools.cell_present[q] ||
                        dut.pooled.pools.return_cell[q] != addr);
            end
        end
    end
    `undef TM20_PHYSICAL_INVARIANT

    if (CHECK_GROUP == 195 && PROFILE == PRIMARY) begin : g_primary_physical_return
        import tm_memory_tx_pkg::*;
        // Instantiate the old assignment relation for independent
        // descriptor, physical address, and ordinal witnesses.
        logic [N_RX-1:0] cleanup_owner, cleanup_takes_cell;
        logic [N_TX-1:0] tx_owner;
        logic [N_TX:0] returns;

        for (genvar p = 0; p < N_RX; p++) begin : g_ingress
            `define TM20_RETURN_LANE dut.rx.g_ingress[p].lane
            assign cleanup_owner[p] = pending[p] && `TM20_RETURN_LANE.cleanup_q.owner.desc == witness;
            assign cleanup_takes_cell[p] = cleanup_owner[p] && `TM20_RETURN_LANE.cleanup_take &&
                cleanup_remaining[p] != 0;
            always @(posedge clk) if (!history && rst_n && cleanup_owner[p] && cleanup_remaining[p] != 0) begin
                // Instantiate the joint old relation at the cleanup frontier.
                assume (assignment_ordinal < assignment_extent && int'(assignment_extent) <= FRAME_CELLS);
                assume (cleanup_head[p] == link_witness);
            end
            `undef TM20_RETURN_LANE
        end
        for (genvar p = 0; p <= N_TX; p++) begin : g_port
            assign returns[p] = dut.pooled.pools.cell_present[p] && dut.pooled.pools.return_desc[p] == witness;
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            `define TM20_RETURN_TX dut.pooled.system.controller.g_tx[p]
            wire queue_binding_t active_owner = dut.pooled.system.active_owner[p];
            wire tx_cell_t head = `TM20_RETURN_TX.head_cell;
            assign tx_owner[p] = active_owner.present && active_owner.desc == witness;
            always @(posedge clk) if (!history && rst_n) begin
                // Group 68 gives the old one-hot FIFO selection. Group
                // 165 supplies the accepted retirement ordinal separately
                // from the physical address being checked here.
                if (returns[p]) begin
                    assume ($onehot(`TM20_RETURN_TX.slots.consume));
                    assume (tx_owner[p] && head.position == assignment_ordinal &&
                        assignment_ordinal < assignment_extent && int'(assignment_extent) <= FRAME_CELLS);
                end
                for (int slot = 0; slot < DATA_SLOTS; slot++) begin
                    automatic tx_cell_t reference = `TM20_RETURN_TX.slots.cell_ref[slot];
                    if (returns[p] && `TM20_RETURN_TX.slots.consume[slot])
                        assume (`TM20_RETURN_TX.slots.state[slot] == BUFFERED &&
                            reference.desc == witness && reference.position == assignment_ordinal &&
                            reference.address == link_witness);
                end
                if (returns[p]) begin
                    a_primary_tx_returns_the_accepted_assignment: assert (
                        dut.pooled.pools.return_cell[p] == link_witness);
                    c_old_tx_interior_return: cover (assignment_ordinal + 1'b1 < assignment_extent);
                    c_old_tx_terminal_return: cover (assignment_ordinal + 1'b1 == assignment_extent);
                end
            end
            `undef TM20_RETURN_TX
        end

        always @(posedge clk) if (!history && rst_n) begin
            // The composed descriptor partition makes these old consumer
            // roles exclusive. Group 17 identifies the selected cleanup.
            assume ($onehot0({cleanup_owner, tx_owner}));
            a_primary_cleanup_event_reaches_pool: assert (returns[N_TX] == (|cleanup_takes_cell));
            if (returns[N_TX])
                a_primary_cleanup_returns_the_accepted_assignment: assert (
                    dut.pooled.pools.return_cell[N_TX] == link_witness);
            c_old_cleanup_return: cover (returns[N_TX]);
            a_primary_descriptor_retires_at_most_once_on_one_edge: assert ($onehot0(returns));
        end
    end

    if (CHECK_GROUP inside {196, 197} && PROFILE == PRIMARY) begin : g_primary_first_return_witness
        localparam int FRAME_BYTES = CHECK_GROUP == 196 ? 65 : 64;
        cell_id_t first_address;
        logic known;
        logic [N_RX-1:0] accepted_first;
        for (genvar p = 0; p < N_RX; p++) begin : g_ingress
            assign accepted_first[p] = ram_write.enable && dut.rx.write_grant.ingress == rx_id_t'(p) &&
                staged_desc[p] == witness && dut.rx.g_ingress[p].lane.staged_head.position == 0;
        end
        logic [N_TX:0] descriptor_returns;
        for (genvar p = 0; p <= N_TX; p++) begin : g_pool_return
            assign descriptor_returns[p] = dut.pooled.pools.desc_present[p] &&
                dut.pooled.pools.return_desc[p] == witness;
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                known <= 0;
                first_address <= '0;
            end else if (|descriptor_returns) begin
                known <= 0;
            end else if (|accepted_first) begin
                known <= 1;
                first_address <= ram_write.address;
            end
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            wire queue_binding_t frame = dut.pooled.system.active_owner[p];
            wire tx_cell_t head = dut.pooled.system.controller.g_tx[p].head_cell;
            wire first_return = known && frame.present && frame.desc == witness &&
                frame.metadata.length == FRAME_BYTES && head.position == 0 && dut.pooled.pools.cell_present[p];
            always @(posedge clk) if (history && rst_n && first_return) begin
                a_primary_first_return_matches_accepted_write: assert (dut.pooled.pools.return_cell[p] == first_address);
                if (CHECK_GROUP == 197 && p == 0)
                    c_primary_neighbor_returns_its_single_live_assignment: cover (
                        dut.pooled.tx_final[p] && dut.pooled.pools.return_cell[p] == first_address);
            end
        end
    end

    if (CHECK_GROUP == 198 && PROFILE == PRIMARY) begin : g_primary_consumer_assignment
        import tm_memory_tx_pkg::*;
        import tm_scheduler_pkg::*;
        localparam int ORDINAL_WIDTH = $clog2(FRAME_CELLS);
        typedef logic [ORDINAL_WIDTH-1:0] ordinal_index_t;
        cell_id_t [FRAME_CELLS-1:0] written_address;
        cell_count_t [N_RX-1:0] write_ordinal;
        wire rx_id_t writer = dut.rx.write_grant.ingress;
        wire write_here = ram_write.enable && staged_desc[writer] == witness;
        always @(posedge clk) if (rst_n && write_here && int'(write_ordinal[writer]) < FRAME_CELLS)
            written_address[ordinal_index_t'(write_ordinal[writer])] <= ram_write.address;

        for (genvar p = 0; p < N_RX; p++) begin : g_cleanup
            `define TM20_PRIMARY_CLEANUP dut.rx.g_ingress[p].lane
            assign write_ordinal[p] = `TM20_PRIMARY_CLEANUP.staged_head.position;
            wire watched = pending[p] && `TM20_PRIMARY_CLEANUP.cleanup_q.owner.desc == witness;
            wire takes = `TM20_PRIMARY_CLEANUP.cleanup_take && cleanup_remaining[p] != 0;
            wire installs = mark[p] && abort_desc[p] == witness;
            wire installs_prefix = installs && `TM20_PRIMARY_CLEANUP.chain_after_write.present &&
                `TM20_PRIMARY_CLEANUP.chain_after_write.slot == `TM20_PRIMARY_CLEANUP.abort_slot;
            cell_count_t reclaimed;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    reclaimed <= '0;
                else if (installs)
                    reclaimed <= '0;
                else if (watched && takes)
                    reclaimed <= reclaimed + 1'b1;
            end
            wire consistent = !watched || cleanup_remaining[p] == 0 ||
                (int'(reclaimed) + int'(cleanup_remaining[p]) <= FRAME_CELLS &&
                 cleanup_head[p] == written_address[ordinal_index_t'(reclaimed)]);
            always @(posedge clk) if (rst_n && ingress_witness == rx_id_t'(p)) begin
                if (!history) begin
                    assume (consistent);
                    assume (!watched || (!write_here && !mark[p]));
                    // Accepted-write publication and abort proofs supply
                    // the ordered prefix through the mark, including a
                    // first accepted assignment made on the mark edge.
                    if (installs_prefix) begin
                        assume (int'(`TM20_PRIMARY_CLEANUP.chain_after_write.assigned) inside {[1:FRAME_CELLS]});
                        assume (`TM20_PRIMARY_CLEANUP.chain_after_write.head ==
                            ((write_here && write_ordinal[writer] == 0) ? ram_write.address : written_address[0]));
                    end
                    if (watched && takes && cleanup_remaining[p] > 1)
                        assume (dut.pooled.system.links.successors[cleanup_head[p]] ==
                            written_address[ordinal_index_t'(reclaimed + 1'b1)]);
                    c_primary_walks_nonterminal_cleanup_assignment: cover (watched && takes && cleanup_remaining[p] > 1);
                    c_primary_installs_assignment_on_abort_edge: cover (installs_prefix && write_here && write_ordinal[writer] == 0);
                end else begin
                    a_primary_cleanup_frontier_keeps_accepted_assignment: assert (consistent);
                end
            end
            `undef TM20_PRIMARY_CLEANUP
        end

        wire tx_issue_t issue = dut.pooled.system.issue;
        wire cell_lookup_t lookup = dut.pooled.system.tx_lookup;
        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            `define TM20_PRIMARY_TX dut.pooled.system.controller.g_tx[p]
            wire queue_binding_t binding = dut.pooled.system.binding[p];
            wire slot_index_t active_bank = dut.pooled.system.active_index[p];
            wire issue_here = issue.enable && issue.egress == tx_id_t'(p);
            wire watched_issue = issue_here && issue.cell_ref.desc == witness;
            wire bind_here = binding.present && binding.desc == witness;
            for (genvar bank = 0; bank < FRAME_SLOTS; bank++) begin : g_reader
                wire queue_binding_t frame = active_bank == slot_index_t'(bank) ?
                    dut.pooled.system.active_owner[p] : dut.pooled.system.next_owner[p];
                wire watched = frame.present && frame.desc == witness;
                wire cell_count_t position = `TM20_PRIMARY_TX.reader.traversal[bank].position;
                wire cell_id_t address = `TM20_PRIMARY_TX.reader.traversal[bank].address;
                wire is_unread = position < frame.metadata.cells;
                wire consistent = !watched || !is_unread ||
                    address == written_address[ordinal_index_t'(position)];
                always @(posedge clk) if (rst_n && egress_witness == tx_id_t'(p)) begin
                    if (!history) begin
                        assume (!watched || int'(frame.metadata.cells) inside {[1:FRAME_CELLS]});
                        assume (consistent);
                        // A published frame or its physical binding has
                        // left the RX generation. FP-DESC gives no write.
                        assume (!(watched || bind_here) || !write_here);
                        // Instantiate the old adjacent-link relation for
                        // the reader that uses this bank before the edge.
                        if (watched && is_unread && int'(position) + 1 < int'(frame.metadata.cells) &&
                                issue_here && `TM20_PRIMARY_TX.reader.read_index == slot_index_t'(bank))
                            assume (dut.pooled.system.links.successors[address] ==
                                written_address[ordinal_index_t'(position + 1'b1)]);
                    end else begin
                        a_primary_unread_frontier_keeps_accepted_assignment: assert (consistent);
                    end
                end
            end
            for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_data_slot
                wire tx_cell_t ref_cell = `TM20_PRIMARY_TX.slots.cell_ref[s];
                wire live = `TM20_PRIMARY_TX.slots.state[s] != FREE && ref_cell.desc == witness;
                wire consistent = !live || (int'(ref_cell.position) < FRAME_CELLS &&
                    ref_cell.address == written_address[ordinal_index_t'(ref_cell.position)]);
                always @(posedge clk) if (rst_n && egress_witness == tx_id_t'(p)) begin
                    if (!history) begin
                        assume (consistent);
                        // Existing ordered-slot proof associates every
                        // nonfree slot with a currently bound generation.
                        assume (!live || !write_here);
                    end else begin
                        a_primary_live_slot_keeps_accepted_assignment: assert (consistent);
                    end
                end
            end
            always @(posedge clk) if (!history && rst_n && egress_witness == tx_id_t'(p)) begin
                // Accepted publication and ordered FIFO fix the first
                // written address independently from the reader position.
                assume (!bind_here || binding.metadata.first_cell == written_address[0]);
                // Group 68 establishes which bank supplies the next
                // unread cell. Keep these premises about role and ordinal.
                if (watched_issue) begin
                    automatic queue_binding_t owner = `TM20_PRIMARY_TX.reader.active_unread ?
                        dut.pooled.system.active_owner[p] : dut.pooled.system.next_owner[p];
                    automatic slot_index_t bank = `TM20_PRIMARY_TX.reader.read_index;
                    assume (owner.present && owner.desc == witness &&
                        issue.cell_ref.position == `TM20_PRIMARY_TX.reader.traversal[bank].position &&
                        issue.cell_ref.position < owner.metadata.cells);
                    a_primary_issue_names_accepted_assignment: assert (int'(issue.cell_ref.position) < FRAME_CELLS &&
                        issue.cell_ref.address == written_address[ordinal_index_t'(issue.cell_ref.position)]);
                    c_primary_issues_nonterminal_assignment: cover (lookup.enable);
                end
            end
            `undef TM20_PRIMARY_TX
        end
    end

    if (CHECK_GROUP inside {199, 200} && PROFILE == PRIMARY) begin : g_primary_reader_address_witness
        wire tx_issue_t issue = dut.pooled.system.issue;
        wire second_write = ram_write.enable && dut.rx.write_grant.ingress == 0 &&
            staged_desc[0] == witness && dut.rx.g_ingress[0].lane.staged_head.position == 1;
        cell_id_t second_address;
        logic known;
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                known <= 0;
                second_address <= '0;
            end else if (second_write) begin
                known <= 1;
                second_address <= ram_write.address;
            end
        end
        always @(posedge clk) if (history && rst_n && issue.enable &&
                issue.cell_ref.desc == witness && issue.cell_ref.position == 1) begin
            a_primary_second_issue_names_accepted_write: assert (known && issue.cell_ref.address == second_address);
            if (CHECK_GROUP == 200)
                c_primary_second_issue_preserves_neighbor_write: cover (known && issue.cell_ref.address == second_address);
        end
    end

    if (CHECK_GROUP inside {201, 202} && PROFILE == PRIMARY) begin : g_primary_assignment_pair
        localparam bit STEP = CHECK_GROUP == 201;
        desc_id_t [1:0] descriptor;
        cell_count_t [1:0] ordinal;
        assign descriptor = {other_assignment_descriptor, witness};
        assign ordinal = {other_assignment_ordinal, assignment_ordinal};
        wire different = {descriptor[0], ordinal[0]} != {descriptor[1], ordinal[1]};
        wire adjacent = descriptor[0] == descriptor[1] && int'(ordinal[0]) + 1 == int'(ordinal[1]);
        wire [N_CELL-1:0] free_bits = dut.pooled.pools.cells.free_bits;
        cell_id_t [1:0] address;
        logic [1:0] live, writes;
        wire rx_id_t writer = dut.rx.write_grant.ingress;
        cell_count_t [N_RX-1:0] write_ordinal;
        cell_count_t [N_RX-1:0] reclaimed;
        cell_id_t [N_RX-1:0] open_tail;
        for (genvar p = 0; p < N_RX; p++) begin : g_rx
            assign write_ordinal[p] = dut.rx.g_ingress[p].lane.staged_head.position;
            assign open_tail[p] = dut.rx.g_ingress[p].lane.chain_q.tail;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    reclaimed[p] <= '0;
                else if (mark[p])
                    reclaimed[p] <= '0;
                else if (dut.rx.g_ingress[p].lane.cleanup_take && cleanup_remaining[p] != 0)
                    reclaimed[p] <= reclaimed[p] + 1'b1;
            end
        end
        wire rx_id_t cleanup_lane = dut.rx.cleanup_grant.ingress;
        wire cell_id_t [N_TX:0] expected_address;
        wire cell_count_t [N_TX:0] expected_ordinal;
        wire desc_id_t [N_TX:0] expected_descriptor;
        assign expected_address[N_TX] = cleanup_head[cleanup_lane];
        assign expected_descriptor[N_TX] = dut.cleanup_desc;
        assign expected_ordinal[N_TX] = reclaimed[cleanup_lane];
        for (genvar p = 0; p < N_TX; p++) begin : g_tx
            wire tx_cell_t head = dut.pooled.system.controller.g_tx[p].head_cell;
            assign expected_address[p] = head.address;
            assign expected_descriptor[p] = head.desc;
            assign expected_ordinal[p] = head.position;
        end
        for (genvar p = 0; p <= N_TX; p++) begin : g_return
            always @(posedge clk) if (STEP && !history && rst_n && dut.pooled.pools.cell_present[p]) begin
                // Apply the old bitmap relation to the live consumer's
                // reference, before looking at the emitted pool address.
                assume (!free_bits[expected_address[p]]);
                a_primary_physical_return_keeps_preedge_consumer: assert (
                    dut.pooled.pools.return_cell[p] == expected_address[p]);
                a_primary_physical_return_uses_allocated_bit: assert (!free_bits[dut.pooled.pools.return_cell[p]]);
            end
        end
        for (genvar k = 0; k < 2; k++) begin : g_pair_member
            logic [N_TX:0] consumes;
            assign writes[k] = ram_write.enable && staged_desc[writer] == descriptor[k] &&
                write_ordinal[writer] == ordinal[k];
            for (genvar p = 0; p <= N_TX; p++) begin : g_consumer
                assign consumes[p] = dut.pooled.pools.cell_present[p] &&
                    {expected_descriptor[p], expected_ordinal[p]} == {descriptor[k],ordinal[k]};
                always @(posedge clk) if (STEP && !history && rst_n && dut.pooled.pools.cell_present[p]) begin
                    // Instantiate the old injective assignment relation
                    // at this independent watched pair and the caller's
                    // pre-edge consumer. The emitted address is not input.
                    if (live[k])
                        assume (consumes[p] == (expected_address[p] == address[k]));
                end
            end
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    live[k] <= 0;
                else if (writes[k])
                    live[k] <= 1;
                else if (|consumes)
                    live[k] <= 0;
            end
            always @(posedge clk) if (rst_n && writes[k])
                address[k] <= ram_write.address;

            always @(posedge clk) if (rst_n) begin
                assume (int'(ordinal[k]) < FRAME_CELLS);
                if (STEP && !history) begin
                    assume (!live[k] || !free_bits[address[k]]);
                    // A staged receiver writes its next ordinal once in
                    // the same generation before a consuming role exists.
                    assume (!writes[k] || !live[k]);
                    c_primary_writes_while_other_assignment_lives: cover (different && writes[k] && live[1-k]);
                end else if (STEP) begin
                    a_primary_live_assignment_has_allocated_bit: assert (!live[k] || !free_bits[address[k]]);
                end
            end
        end
        wire cell_append_t append = dut.pooled.system.link_append;
        wire appends = ram_write.enable && write_ordinal[writer] != 0;
        always @(posedge clk) if (STEP && rst_n) begin
            if (!history) begin
                assume (!different || live != '1 || address[0] != address[1]);
                // The accepted-write proof ties an append to its old open
                // tail. Instantiate the old assignment relation at that
                // tail, independently of the actual link-RAM input mux.
                if (appends && live[0])
                    assume ((open_tail[writer] == address[0]) ==
                        ({staged_desc[writer], write_ordinal[writer]-1'b1} == {descriptor[0],ordinal[0]}));
                // A new generation cannot start while a later ordinal of
                // the same descriptor's earlier generation remains live.
                assume (!adjacent || !writes[0] || !live[1]);
                if (adjacent && (&live))
                    assume (dut.pooled.system.links.successors[address[0]] == address[1]);
                a_primary_append_names_accepted_pair: assert (append.enable == appends &&
                    (!appends || {append.predecessor, append.successor} == {open_tail[writer], ram_write.address}));
                a_primary_new_assignment_takes_old_free_bit: assert (!ram_write.enable || free_bits[ram_write.address]);
                c_primary_binds_live_adjacent_pair: cover (adjacent && live[0] && writes[1]);
            end else begin
                a_primary_distinct_live_assignments_keep_distinct_addresses: assert (
                    !different || live != '1 || address[0] != address[1]);
                a_primary_live_adjacent_link_keeps_accepted_successor: assert (!adjacent || live != '1 ||
                    dut.pooled.system.links.successors[address[0]] == address[1]);
            end
        end
        always @(posedge clk) if (!STEP && history && rst_n && !$past(rst_n)) begin
            a_primary_reset_invalidates_both_assignments: assert (live == '0 && (&free_bits));
            c_primary_reset_reaches_both_empty_assignments: cover (live == '0 && (&free_bits));
        end
    end

    if (CHECK_GROUP inside {203, 204, 205} && PROFILE == PRIMARY) begin : g_primary_assignment_interval
        wire rx_id_t writer = dut.rx.write_grant.ingress;
        wire wrote = ram_write.enable && staged_desc[writer] == witness;
        cell_count_t [N_RX-1:0] write_ordinal, reclaimed;
        logic [N_RX-1:0] allocates;
        logic [N_TX:0] retires, completes, retires_watched_ordinal;
        cell_count_t accepted_extent, retired_prefix;
        logic live_assignment;
        for (genvar p = 0; p < N_RX; p++) begin : g_rx
            assign write_ordinal[p] = dut.rx.g_ingress[p].lane.staged_head.position;
            assign allocates[p] = dut.reserve_commit[p] && dut.grant_desc[p] == witness;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    reclaimed[p] <= '0;
                else if (mark[p])
                    reclaimed[p] <= '0;
                else if (dut.rx.g_ingress[p].lane.cleanup_take && cleanup_remaining[p] != 0)
                    reclaimed[p] <= reclaimed[p] + 1'b1;
            end
        end
        cell_count_t [N_TX:0] retiring_ordinal;
        for (genvar p = 0; p <= N_TX; p++) begin : g_return
            if (p == N_TX)
                assign retiring_ordinal[p] = reclaimed[dut.rx.cleanup_grant.ingress];
            else
                assign retiring_ordinal[p] = dut.pooled.system.controller.g_tx[p].head_cell.position;
            assign retires[p] = dut.pooled.pools.cell_present[p] && dut.pooled.pools.return_desc[p] == witness;
            assign completes[p] = dut.pooled.pools.desc_present[p] && dut.pooled.pools.return_desc[p] == witness;
            assign retires_watched_ordinal[p] = retires[p] && retiring_ordinal[p] == assignment_ordinal;
        end

        // The two ledgers have separate state transitions. The first counts
        // written and retired cells. The second observes the watched ordinal
        // by its actual accepted write and the old consuming ordinal.
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                accepted_extent <= '0;
                retired_prefix <= '0;
                live_assignment <= 0;
            end else if ((|allocates) || (|completes)) begin
                accepted_extent <= '0;
                retired_prefix <= '0;
                live_assignment <= 0;
            end else begin
                if (wrote)
                    accepted_extent <= accepted_extent + 1'b1;
                if (|retires)
                    retired_prefix <= retired_prefix + 1'b1;
                if (|retires_watched_ordinal)
                    live_assignment <= 0;
                else if (wrote && write_ordinal[writer] == assignment_ordinal)
                    live_assignment <= 1;
            end
        end
        always @(posedge clk) if ((history || CHECK_GROUP == 204) && rst_n) begin
            assume (int'(assignment_ordinal) < FRAME_CELLS);
            // RX prefix producer 122/171 and the descriptor phase map:
            // this lifetime writes a contiguous, bounded ordinal prefix.
            if (CHECK_GROUP == 203)
                assume (!wrote || (write_ordinal[writer] == accepted_extent && int'(accepted_extent) < FRAME_CELLS));
            // The nonphysical retirement frontier supplies oldest ordinal.
            assume ($onehot0(retires));
            for (int p = 0; p <= N_TX; p++) begin
                assume (!retires[p] || retiring_ordinal[p] == retired_prefix);
                if (CHECK_GROUP == 203)
                    assume (!retires[p] || retired_prefix < accepted_extent);
            end
            assume (!(|allocates) || (!wrote && !(|{retires, completes})));
            assume (!(|completes) || !wrote);
            assume (!wrote || !(|retires));
            if (CHECK_GROUP == 203) begin
                assume (!(|completes) || int'(accepted_extent) == int'(retired_prefix) + int'(|retires));
                a_primary_written_and_retired_prefixes_are_ordered: assert (
                    retired_prefix <= accepted_extent && int'(accepted_extent) <= FRAME_CELLS);
                a_primary_live_interval_matches_accepted_ordinal: assert (live_assignment ==
                    (assignment_ordinal >= retired_prefix && assignment_ordinal < accepted_extent));
                c_primary_consumes_the_watched_ordinal: cover (live_assignment && (|retires_watched_ordinal));
            end else if (!history) begin
                assume (retired_prefix <= accepted_extent && int'(accepted_extent) <= FRAME_CELLS);
            end
        end

        if (CHECK_GROUP == 205) begin : g_extent_reset
            always @(posedge clk) if (history && rst_n && !$past(rst_n)) begin
                a_primary_extent_reset_is_empty: assert (accepted_extent == 0 && retired_prefix == 0 && !live_assignment);
                c_primary_extent_restarts_empty: cover (accepted_extent == 0 && retired_prefix == 0 && !live_assignment);
            end
        end

        if (CHECK_GROUP == 204) begin : g_extent_by_role
            `define TM20_ROLE_EXTENT(label, predicate) \
                if (!history) assume (predicate); else label: assert (predicate);
            logic [N_RX-1:0] receives, aborts;
            logic published;
            cell_count_t published_extent;
            wire publishes = publication.present && publication.desc == witness;
            wire final_waiting = dut.rx.publication_valid_q && dut.rx.publication_q.desc == witness;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    published <= 0;
                else if ((|allocates) || (|completes))
                    published <= 0;
                else if (publishes)
                    published <= 1;
            end
            always @(posedge clk) if (rst_n && publishes)
                published_extent <= publication.metadata.cells;

            for (genvar p = 0; p < N_RX; p++) begin : g_rx
                `define TM20_EXTENT_LANE dut.rx.g_ingress[p].lane
                wire owns_prefix = `TM20_EXTENT_LANE.chain_q.present &&
                    `TM20_EXTENT_LANE.owner[`TM20_EXTENT_LANE.chain_q.slot].desc == witness;
                wire installed = mark[p] && abort_desc[p] == witness;
                wire selected = wrote && writer == rx_id_t'(p);
                assign receives[p] = owns_prefix;
                assign aborts[p] = pending[p] && `TM20_EXTENT_LANE.cleanup_q.owner.desc == witness;
                always @(posedge clk) if (rst_n && initialized) begin
                    // The accepted write follows its own old open prefix
                    // (122/171), or begins at zero in a fresh receive slot.
                    if (selected)
                        assume (write_ordinal[p] == (owns_prefix ? `TM20_EXTENT_LANE.chain_q.assigned : '0) &&
                            int'(write_ordinal[p]) < FRAME_CELLS);
                    assume (!aborts[p] || !mark[p]);
                    if (installed) begin
                        // The marked descriptor owns its whole receive
                        // prefix, including any concurrent accepted write.
                        assume (!(|receives) || owns_prefix);
                        assume (!wrote || selected);
                        assume ((!owns_prefix && !selected) || (`TM20_EXTENT_LANE.chain_after_write.present &&
                            `TM20_EXTENT_LANE.chain_after_write.slot == `TM20_EXTENT_LANE.abort_slot));
                        assume (!`TM20_EXTENT_LANE.chain_after_write.present ||
                            `TM20_EXTENT_LANE.chain_after_write.slot != `TM20_EXTENT_LANE.abort_slot ||
                            owns_prefix || selected);
                    end
                    `TM20_ROLE_EXTENT(a_primary_rx_extent_is_accepted_prefix, !owns_prefix ||
                        `TM20_EXTENT_LANE.chain_q.assigned == accepted_extent)
                    `TM20_ROLE_EXTENT(a_primary_cleanup_extent_is_accepted_prefix, !aborts[p] ||
                        int'(cleanup_remaining[p]) + int'(reclaimed[p]) == int'(accepted_extent))
                end
                `undef TM20_EXTENT_LANE
            end
            for (genvar p = 0; p < N_TX; p++) begin : g_tx
                wire queue_binding_t frame = dut.pooled.system.active_owner[p];
                wire [31:0] beats = (int'(frame.metadata.length) + 7) / 8;
                always @(posedge clk) if (rst_n && initialized && (retires[p] || completes[p])) begin
                    // Ordered retirement and the publication-to-bank proof
                    // supply an active publication and its exact ordinal.
                    assume (published && frame.present && frame.desc == witness &&
                        frame.metadata.cells == published_extent && retiring_ordinal[p] < frame.metadata.cells);
                    a_primary_tx_retirement_inside_accepted_extent: assert (retiring_ordinal[p] < accepted_extent);
                    if (completes[p]) begin
                        // The accepted terminal beat has one beat left, so
                        // its cell ordinal includes any partial last cell.
                        assume (retires[p] && legal_published_shape(int'(frame.metadata.length), frame.metadata.cells) &&
                            int'(retiring_ordinal[p]) == (int'(beats) - 1) / (CELL_W / DATA_W));
                        a_primary_terminal_tx_consumes_last_assignment: assert (
                            int'(retired_prefix) + 1 == int'(accepted_extent));
                    end
                end
            end
            always @(posedge clk) if (rst_n && initialized) begin
                assume ($onehot0({receives, aborts, final_waiting, published}));
                assume (!wrote || !(|{aborts,final_waiting,published}));
                // The unique logical receive role agrees with the staged
                // writer. A generation cannot retire while in that role.
                assume (!wrote || !(|receives) || receives[writer]);
                assume (!(|receives) || (retired_prefix == 0 && !(|{retires,completes})));
                assume (!publishes || final_waiting);
                if (retires[N_TX])
                    assume (aborts[dut.rx.cleanup_grant.ingress] && cleanup_remaining[dut.rx.cleanup_grant.ingress] != 0 &&
                        retiring_ordinal[N_TX] == reclaimed[dut.rx.cleanup_grant.ingress]);
                if (completes[N_TX]) begin
                    assume (aborts[dut.rx.cleanup_grant.ingress] && cleanup_remaining[dut.rx.cleanup_grant.ingress] <= 1 &&
                        reclaimed[dut.rx.cleanup_grant.ingress] == retired_prefix &&
                        retires[N_TX] == (cleanup_remaining[dut.rx.cleanup_grant.ingress] == 1));
                    a_primary_terminal_abort_consumes_entire_assignment: assert (
                        int'(retired_prefix) + int'(|retires) == int'(accepted_extent));
                end
                `TM20_ROLE_EXTENT(a_primary_extent_has_a_lifetime_role, accepted_extent == 0 ||
                    (|{receives, aborts, final_waiting, published}))
                `TM20_ROLE_EXTENT(a_primary_finalization_keeps_accepted_extent, !final_waiting ||
                    dut.rx.publication_q.metadata.cells == accepted_extent)
                `TM20_ROLE_EXTENT(a_primary_publication_keeps_accepted_extent, !published || published_extent == accepted_extent)
                a_primary_next_write_extends_accepted_prefix: assert (!wrote ||
                    write_ordinal[writer] == accepted_extent && int'(accepted_extent) < FRAME_CELLS);
                a_primary_cleanup_retirement_inside_accepted_extent: assert (!retires[N_TX] ||
                    retiring_ordinal[N_TX] < accepted_extent);
            end
            `undef TM20_ROLE_EXTENT
        end
    end
