    if (CHECK_GROUP inside {74, 76}) begin : g_unmaterialized_reservation
        localparam int MAX_RESERVED_FREE = N_RX * (FRAME_CELLS + RX_STAGING_CELLS);
        int lane_reserved[N_RX], lane_after_edge[N_RX];
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_CREDIT_LANE dut.rx.g_ingress[p].lane
            wire receiving = `TM20_CREDIT_LANE.receiving_live;
            wire current_chain = `TM20_CREDIT_LANE.chain_q.present &&
                `TM20_CREDIT_LANE.chain_q.slot == `TM20_CREDIT_LANE.receiving_slot_q;
            wire receive_owner_t receiving_owner = `TM20_CREDIT_LANE.owner[`TM20_CREDIT_LANE.receiving_slot_q];
            wire cell_count_t original_credit = `TM20_CREDIT_LANE.cleanup_q.owner.cells;
            wire cell_count_t materialized = current_chain ? `TM20_CREDIT_LANE.chain_q.assigned : '0;
            wire cell_count_t receive_credit = receiving ? receiving_owner.cells : '0;
            wire signed [CELL_COUNT_W:0] older_unwritten =
                $signed({1'b0, cell_count_t'(`TM20_CREDIT_LANE.closed_q)}) -
                $signed({1'b0, cell_count_t'(`TM20_CREDIT_LANE.receiving_closed_q)});
            wire returns_cell = `TM20_CREDIT_LANE.cleanup_take && cleanup_remaining[p] != 0;
            wire terminal = `TM20_CREDIT_LANE.cleanup_done;
            int claimed, accounted_bytes, anticipated;
            always_comb begin
                claimed = int'(older_unwritten) +
                    (receiving ? int'(receive_credit) - int'(materialized) : 0) +
                    (pending[p] ? int'(original_credit) - int'(cleanup_remaining[p]) : 0);
                accounted_bytes = int'(`TM20_CREDIT_LANE.bytes_left_q) +
                    8 * int'(`TM20_CREDIT_LANE.word_q) + 64 * int'(`TM20_CREDIT_LANE.position_q);
                anticipated = int'(claimed) +
                    (`TM20_CREDIT_LANE.owner_insert ? int'(`TM20_CREDIT_LANE.granted_owner.cells) : 0) -
                    int'(`TM20_CREDIT_LANE.write_take) + int'(returns_cell) -
                    (terminal ? int'(original_credit) : 0);
            end
            assign lane_reserved[p] = claimed;
            assign lane_after_edge[p] = anticipated;

            if (CHECK_GROUP == 74) begin : g_edges
                always @(posedge clk) if (history && rst_n) begin
                    // Proved by receiving-physical-count, ingress-descriptor-handoff,
                    // and publication-shape on this composition with legal schedulers.
                    assume (!receiving || (int'(`TM20_CREDIT_LANE.position_q) ==
                        int'(materialized) + int'(`TM20_CREDIT_LANE.receiving_closed_q) &&
                        (!current_chain || `TM20_CREDIT_LANE.closed_q == `TM20_CREDIT_LANE.receiving_closed_q)));
                    assume (!`TM20_CREDIT_LANE.write_take || (`TM20_CREDIT_LANE.closed_q != 0 &&
                        (`TM20_CREDIT_LANE.same_receive_write == (receiving && older_unwritten == 0))));
                    assume (!receiving || older_unwritten != 0 || `TM20_CREDIT_LANE.closed_q == 0 ||
                        (!`TM20_CREDIT_LANE.staged_head.final_cell &&
                         `TM20_CREDIT_LANE.staged_head.position == materialized));
                    assume (int'(`TM20_CREDIT_LANE.stage_used) <= RX_STAGING_CELLS &&
                        (!pending[p] || (!receiving && !mark[p])));
                    assume (!`TM20_CREDIT_LANE.owner_insert || legal_published_shape(
                        int'(`TM20_CREDIT_LANE.head.metadata.length), `TM20_CREDIT_LANE.granted_owner.cells));
                    assume (!`TM20_CREDIT_LANE.owner_insert ||
                        (`TM20_CREDIT_LANE.closed_q == 0 ||
                         `TM20_CREDIT_LANE.staged_head.slot != `TM20_CREDIT_LANE.status_tail_q));
                    assume (!`TM20_CREDIT_LANE.chain_q.present || (receiving && current_chain) ||
                        (`TM20_CREDIT_LANE.closed_q != 0 &&
                         `TM20_CREDIT_LANE.staged_head.slot == `TM20_CREDIT_LANE.chain_q.slot));
                    a_reservation_covers_frame_length: assert (!receiving ||
                        (accounted_bytes inside {[MIN_FRAME_BYTES:MAX_FRAME_BYTES]} &&
                         int'(receive_credit) == (accounted_bytes + 63) / 64));
                    a_reservation_receive_bytes_nonzero: assert (!receiving || `TM20_CREDIT_LANE.bytes_left_q != 0);
                    a_reservation_older_suffix_range: assert (older_unwritten >= 0 &&
                        int'(`TM20_CREDIT_LANE.closed_q) <= RX_STAGING_CELLS &&
                        (receiving || `TM20_CREDIT_LANE.receiving_closed_q == 0));
                    a_reservation_cleanup_range: assert (!pending[p] ||
                        (!receiving && cleanup_remaining[p] <= original_credit && int'(original_credit) <= FRAME_CELLS));
                    a_reservation_for_each_staged_cell: assert (claimed >= int'(`TM20_CREDIT_LANE.closed_q));
                    a_lane_reservation_upper_bound: assert (claimed <= FRAME_CELLS + RX_STAGING_CELLS);
                    if ($past(rst_n))
                        a_lane_reservation_transition: assert (claimed == $past(anticipated));
                    else
                        a_reset_cancels_lane_reservations: assert (claimed == 0);
                end
            end else begin : g_proved_lane_contract
                always @(posedge clk) if (history && rst_n) begin
                    assume (claimed >= int'(`TM20_CREDIT_LANE.closed_q) &&
                            claimed <= FRAME_CELLS + RX_STAGING_CELLS);
                    assume (claimed == ($past(rst_n) ? $past(anticipated) : 0));
                end
            end
            `undef TM20_CREDIT_LANE
        end

        if (CHECK_GROUP == 76) begin : g_pool_composition
            wire cell_count_t pool_reserved = g_reserved_transition.pool_reserved;
            int total_reserved, total_after_edge;
            always_comb begin
                total_reserved = 0;
                total_after_edge = 0;
                for (int p = 0; p < N_RX; p++) begin
                    total_reserved += lane_reserved[p];
                    total_after_edge += lane_after_edge[p];
                end
            end
            always @(posedge clk) if (history && rst_n) begin
                // Subtract the proved F and U recurrences at their common
                // storage width. Every TX retirement adds one to each count.
                assume (pool_reserved == ($past(rst_n) ?
                    $past(pool_reserved + g_reserved_transition.reserved_delta) : '0));
                a_lane_contributions_follow_pool_events: assert (
                    cell_count_t'(total_after_edge - total_reserved) == g_reserved_transition.reserved_delta);
                a_reserved_matches_lane_contributions: assert (int'(pool_reserved) == total_reserved);
                a_initialized_exposes_reserved_credit: assert (reserved_free == (initialized ? pool_reserved : '0));
                a_reserved_free_bound: assert (int'(reserved_free) <= MAX_RESERVED_FREE);
                a_stage_has_reserved_credit: assert (!dut.write_offer || pool_reserved != 0);
            end
        end
    end

    if (CHECK_GROUP == 41) begin : g_write_offer_choice
        // The contract permits canceling an abort-edge prefix before the
        // offer. This candidate never selects that option.
        always @(posedge clk) if (history && rst_n)
            a_candidate_offers_every_grant: assert (dut.rx.write_grant.present == dut.rx.write_offer);
    end

    if (CHECK_GROUP inside {113, 115, 116}) begin : g_widened_credit_step
        `define TM20_CREDIT_ACCOUNTING dut.pooled.pools.accounting
        localparam int DELTA_WIDTH = CELL_COUNT_W + $clog2(N_RX + N_TX + 2);
        wire qid_t queue_id = qid_t'(witness);
        wire ready = `TM20_CREDIT_ACCOUNTING.ready;
        int old_unreserved, old_held;
        int all_spent, all_released, queue_spent, queue_released;
        int next_unreserved, next_held;
        wire [N_Q-1:0][DELTA_WIDTH-1:0] actual_held_next;
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            assign actual_held_next[q] = `TM20_CREDIT_ACCOUNTING.g_held[q].held_next;
        end
        always_comb begin
            old_unreserved = int'(`TM20_CREDIT_ACCOUNTING.unreserved);
            old_held = int'(`TM20_CREDIT_ACCOUNTING.held[queue_id]);
            all_spent = 0;
            all_released = 0;
            queue_spent = 0;
            queue_released = 0;
            for (int rank = 0; rank < N_RX; rank++) begin
                if (`TM20_CREDIT_ACCOUNTING.reserve_commit[rank]) begin
                    all_spent += int'(`TM20_CREDIT_ACCOUNTING.reserve_cells[rank]);
                    if (`TM20_CREDIT_ACCOUNTING.reserve_qid[rank] == queue_id)
                        queue_spent += int'(`TM20_CREDIT_ACCOUNTING.reserve_cells[rank]);
                end
            end
            for (int lane = 0; lane <= N_TX; lane++) begin
                if (`TM20_CREDIT_ACCOUNTING.release_present[lane]) begin
                    all_released += int'(`TM20_CREDIT_ACCOUNTING.release_cells[lane]);
                    if (`TM20_CREDIT_ACCOUNTING.release_qid[lane] == queue_id)
                        queue_released += int'(`TM20_CREDIT_ACCOUNTING.release_cells[lane]);
                end
            end
            next_unreserved = old_unreserved - all_spent + all_released;
            next_held = old_held - queue_released + queue_spent;
        end

        // These edge guards are consequences of old integer conservation,
        // admission's old U bound and release from the correct live credit.
        wire old_unreserved_legal = all_spent <= old_unreserved && old_unreserved + all_released <= N_CELL;
        wire old_queue_legal = queue_spent <= old_unreserved && old_held + old_unreserved <= N_CELL &&
            queue_released <= old_held;
        always @(posedge clk) if (history && rst_n) begin
            if (CHECK_GROUP == 113) begin
                if (ready && old_unreserved_legal)
                    a_unreserved_arithmetic_fits: assert (next_unreserved inside {[0:N_CELL]} &&
                        int'(`TM20_CREDIT_ACCOUNTING.unreserved_next) == next_unreserved);
                if (ready && old_queue_legal)
                    a_held_arithmetic_fits: assert (next_held inside {[0:N_CELL]} &&
                        int'(actual_held_next[queue_id]) == next_held);
                if ($past(rst_n && ready && old_unreserved_legal))
                    a_unreserved_integer_transition: assert (old_unreserved == $past(next_unreserved));
                if (!$past(rst_n))
                    a_reset_credits_match_capacity: assert (old_unreserved == N_CELL && old_held == 0);
                a_physical_reclaim_alone_does_not_release_credit: assert (
                    `TM20_CREDIT_ACCOUNTING.release_present[N_TX] == (dut.cleanup_present && dut.cleanup_done));
            end
            if ($past(rst_n && ready && old_queue_legal))
                a_held_integer_transition: assert (old_held == $past(next_held));
            if (CHECK_GROUP == 116)
                c_legal_one_cell_credit_release: cover (ready && old_queue_legal && queue_released == 1 &&
                    `TM20_CREDIT_ACCOUNTING.release_present[N_TX]);
        end
        `undef TM20_CREDIT_ACCOUNTING
    end

    if (CHECK_GROUP == 114) begin : g_physical_write_credit_step
        localparam int MAX_RESERVED_FREE = N_RX * (FRAME_CELLS + RX_STAGING_CELLS);
        wire [N_CELL-1:0] bitmap = dut.pooled.pools.cells.free_bits;
        always @(posedge clk) if (history && rst_n && initialized) begin
            // Groups 76/79 prove the legal reserved amount and that every
            // staged offer owns some of it, even when unreserved is zero.
            assume (int'(reserved_free) <= MAX_RESERVED_FREE && (!dut.write_offer || reserved_free != 0));
            if (int'(free_cells) <= N_CELL && int'(unreserved) <= N_CELL) begin
                a_free_is_exact_integer_credit_sum: assert (int'(free_cells) == int'(unreserved) + int'(reserved_free));
                if ((|bitmap) == (free_cells != 0))
                    a_reserved_offer_selects_old_free_address: assert (!dut.write_offer ||
                        (dut.write_accept && bitmap[dut.write_id]));
            end
        end
    end

    if (CHECK_GROUP == 131) begin : g_held_credit_ports
        `define TM20_HELD_ACCOUNTING dut.pooled.pools.accounting
        for (genvar rank = 0; rank < N_RX; rank++) begin : g_grant
            always @(posedge clk) if (history && rst_n)
                a_accounting_receives_committed_queue_and_count: assert (
                    `TM20_HELD_ACCOUNTING.reserve_commit[rank] == dut.reserve_commit[rank] &&
                    (!dut.reserve_commit[rank] ||
                     {`TM20_HELD_ACCOUNTING.reserve_qid[rank], `TM20_HELD_ACCOUNTING.reserve_cells[rank]} ==
                     {dut.reserve_qid[rank], dut.reserve_cells[rank]}));
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_return
            always @(posedge clk) if (history && rst_n)
                a_accounting_releases_one_cell_to_its_tx_queue: assert (
                    `TM20_HELD_ACCOUNTING.release_present[p] == dut.pooled.tx_present[p] &&
                    (!dut.pooled.tx_present[p] || (`TM20_HELD_ACCOUNTING.release_cells[p] == 1 &&
                         `TM20_HELD_ACCOUNTING.release_qid[p] == dut.pooled.tx_qid[p])));
        end
        always @(posedge clk) if (history && rst_n) begin
            a_accounting_releases_original_cleanup_credit_to_its_queue: assert (
                `TM20_HELD_ACCOUNTING.release_present[N_TX] == (dut.cleanup_present && dut.cleanup_done) &&
                (!`TM20_HELD_ACCOUNTING.release_present[N_TX] ||
                 {`TM20_HELD_ACCOUNTING.release_qid[N_TX], `TM20_HELD_ACCOUNTING.release_cells[N_TX]} ==
                 {dut.cleanup_qid, dut.cleanup_released}));
            a_credit_roles_stay_idle_until_accounting_is_ready: assert (`TM20_HELD_ACCOUNTING.ready ||
                !(|{dut.reserve_commit, dut.pooled.tx_present, dut.cleanup_done, publication.present}));
        end
        `undef TM20_HELD_ACCOUNTING
    end

    function automatic logic legal_published_shape(input int length, input cell_count_t cells);
        return length inside {[MIN_FRAME_BYTES:MAX_FRAME_BYTES]} &&
            int'(cells) == (length + CELL_W / 8 - 1) / (CELL_W / 8);
    endfunction

    if (CHECK_GROUP inside {122, 123, 124}) begin : g_staged_cell_ordinals
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_ORDINAL_LANE dut.rx.g_ingress[p].lane
            localparam int STAGE_INDEX_WIDTH = $clog2(RX_STAGING_CELLS);
            wire receiving = `TM20_ORDINAL_LANE.receiving_live;
            wire old_prefix = `TM20_ORDINAL_LANE.chain_q.present;
            wire live_prefix_of_receiver = old_prefix &&
                `TM20_ORDINAL_LANE.chain_q.slot == `TM20_ORDINAL_LANE.receiving_slot_q;
            wire wrote = `TM20_ORDINAL_LANE.write_take;
            wire staged_cell_t head = `TM20_ORDINAL_LANE.staged_head;
            wire [N_RX-1:0] selected = N_RX'(dut.rx.write_grant.present) << dut.rx.write_grant.ingress;
            wire physical_write = ram_write.enable && selected[p];
            cell_id_t first_address, last_address;
            logic positions_are_contiguous, receiving_suffix_is_exact, live_generations_in_order;
            logic no_reused_stage_owner, final_at_end_of_completed_frame;
            always_comb begin
                int expected_position, outstanding_receiving;
                status_slot_t owner_slot;
                status_slot_t previous_distance;
                bit follow_same_frame, previous_final;
                positions_are_contiguous = 1;
                receiving_suffix_is_exact = 1;
                live_generations_in_order = 1;
                no_reused_stage_owner = 1;
                expected_position = old_prefix ? int'(`TM20_ORDINAL_LANE.chain_q.assigned) : 0;
                owner_slot = `TM20_ORDINAL_LANE.chain_q.slot;
                previous_distance = '0;
                previous_final = 0;
                follow_same_frame = old_prefix;
                outstanding_receiving = 0;
                for (int offset = 0; offset < RX_STAGING_CELLS; offset++) begin
                    logic [STAGE_INDEX_WIDTH-1:0] index;
                    staged_cell_t entry;
                    bit same_receiver;
                    status_slot_t distance;
                    index = `TM20_ORDINAL_LANE.stage_head_q + STAGE_INDEX_WIDTH'(offset);
                    entry = `TM20_ORDINAL_LANE.stage_metadata[index];
                    distance = entry.slot - `TM20_ORDINAL_LANE.status_head_q;
                    same_receiver = receiving && entry.slot == `TM20_ORDINAL_LANE.receiving_slot_q;
                    if (offset < int'(`TM20_ORDINAL_LANE.closed_q)) begin
                        live_generations_in_order &= int'(distance) < int'(`TM20_ORDINAL_LANE.status_count_q) &&
                            !`TM20_ORDINAL_LANE.status_ready_q[entry.slot] && (!same_receiver || !entry.final_cell);
                        if (offset != 0)
                            live_generations_in_order &= previous_final ? previous_distance < distance :
                                                                         previous_distance == distance;
                        no_reused_stage_owner &= !`TM20_ORDINAL_LANE.owner_insert ||
                            entry.slot != `TM20_ORDINAL_LANE.status_tail_q;
                        positions_are_contiguous &= int'(entry.position) == expected_position &&
                            (!follow_same_frame || entry.slot == owner_slot);
                        receiving_suffix_is_exact &= same_receiver == (offset >= int'(`TM20_ORDINAL_LANE.closed_q) -
                            int'(`TM20_ORDINAL_LANE.receiving_closed_q));
                        outstanding_receiving += int'(same_receiver);
                        expected_position = entry.final_cell ? 0 : int'(entry.position) + 1;
                        owner_slot = entry.slot;
                        follow_same_frame = !entry.final_cell;
                        previous_distance = distance;
                        previous_final = entry.final_cell;
                    end
                end
                receiving_suffix_is_exact &= outstanding_receiving == int'(`TM20_ORDINAL_LANE.receiving_closed_q);
                final_at_end_of_completed_frame = `TM20_ORDINAL_LANE.closed_q == 0 ||
                    previous_final == (`TM20_ORDINAL_LANE.receiving_closed_q == 0);
            end

            always @(posedge clk) if (physical_write) begin
                if (head.position == 0)
                    first_address <= ram_write.address;
                last_address <= ram_write.address;
            end

            always @(posedge clk) if (history && rst_n) begin
                if (CHECK_GROUP == 122) begin
                    // Receive suffix and physical count invariants (10/38),
                    // plus the live slot's protection against new owners (60).
                    assume (receiving_suffix_is_exact && int'(`TM20_ORDINAL_LANE.stage_used) <= RX_STAGING_CELLS);
                    assume (live_generations_in_order && no_reused_stage_owner && final_at_end_of_completed_frame);
                    assume (STAGE_INDEX_WIDTH'(`TM20_ORDINAL_LANE.stage_tail_q - `TM20_ORDINAL_LANE.stage_head_q) ==
                        STAGE_INDEX_WIDTH'(`TM20_ORDINAL_LANE.closed_q));
                    assume (!receiving || int'(`TM20_ORDINAL_LANE.position_q) ==
                        (live_prefix_of_receiver ? int'(`TM20_ORDINAL_LANE.chain_q.assigned) : 0) +
                         int'(`TM20_ORDINAL_LANE.receiving_closed_q));
                    assume (!old_prefix || (receiving && live_prefix_of_receiver) ||
                        (`TM20_ORDINAL_LANE.closed_q != 0 && head.slot == `TM20_ORDINAL_LANE.chain_q.slot));
                    assume (int'(`TM20_ORDINAL_LANE.chain_q.assigned) <= FRAME_CELLS);
                    a_staged_positions_follow_written_prefix: assert (positions_are_contiguous);
                    a_accepted_write_matches_lane: assert (wrote == physical_write);
                    a_noninitial_write_extends_its_old_physical_prefix: assert (!wrote || head.position == 0 ||
                        (old_prefix && head.slot == `TM20_ORDINAL_LANE.chain_q.slot &&
                         head.position == `TM20_ORDINAL_LANE.chain_q.assigned));
                    a_open_prefix_keeps_actual_first_and_last_addresses: assert (!old_prefix ||
                        {`TM20_ORDINAL_LANE.chain_q.head, `TM20_ORDINAL_LANE.chain_q.tail} == {first_address, last_address});
                end
                a_append_names_old_tail_and_accepted_address: assert (!wrote ||
                    (selected[p] && dut.pooled.system.link_append.enable == (head.position != 0) &&
                     (head.position == 0 ||
                      {dut.pooled.system.link_append.predecessor, dut.pooled.system.link_append.successor} ==
                      {last_address, ram_write.address})));
                if (CHECK_GROUP == 124 && p == 0)
                    c_two_writes_install_the_link: cover (wrote && head.final_cell && head.position == 1 &&
                        dut.pooled.system.link_append.enable && dut.pooled.system.link_append.predecessor == last_address);
            end
            `undef TM20_ORDINAL_LANE
        end
    end

    if (CHECK_GROUP inside {133, 134, 135}) begin : g_terminal_stage_extent
        localparam int STAGE_WIDTH = $clog2(RX_STAGING_CELLS);
        wire [STAGE_WIDTH-1:0] slot = STAGE_WIDTH'(witness);
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_EXTENT_LANE dut.rx.g_ingress[p].lane
            wire [STAGE_WIDTH-1:0] distance = slot - `TM20_EXTENT_LANE.stage_head_q;
            wire live = int'(distance) < int'(`TM20_EXTENT_LANE.closed_q);
            wire staged_cell_t entry = `TM20_EXTENT_LANE.stage_metadata[slot];
            wire receive_owner_t entry_owner = `TM20_EXTENT_LANE.owner[entry.slot];
            wire receive_owner_t receiver = `TM20_EXTENT_LANE.owner[`TM20_EXTENT_LANE.receiving_slot_q];
            wire receiving = `TM20_EXTENT_LANE.receiving_live;
            wire terminal_close = `TM20_EXTENT_LANE.assembly_close && `TM20_EXTENT_LANE.head.beat.last;
            wire selected_write = ram_write.enable && dut.rx.write_grant.ingress == rx_id_t'(p);
            wire staged_cell_t written = `TM20_EXTENT_LANE.staged_head;
            wire publishes = publication.present && publication.metadata.source == rx_id_t'(p);
            int receive_bytes;
            assign receive_bytes = 64 * int'(`TM20_EXTENT_LANE.position_q) +
                8 * int'(`TM20_EXTENT_LANE.word_q) + int'(`TM20_EXTENT_LANE.bytes_left_q);

            always @(posedge clk) if (history && rst_n) begin
                if (CHECK_GROUP == 133) begin
                    // Groups 23, 60 and 74 prove that a valid final closure
                    // comes from a live receiver with a checked byte budget.
                    assume (!receiving || (receive_bytes inside {[MIN_FRAME_BYTES:MAX_FRAME_BYTES]} &&
                        `TM20_EXTENT_LANE.bytes_left_q != 0 && int'(receiver.cells) == (receive_bytes + 63) / 64));
                    assume (!terminal_close || receiving);
                    // Groups 9/10 preserve the old ring and disjoint removals.
                    assume (int'(`TM20_EXTENT_LANE.closed_q) <= RX_STAGING_CELLS &&
                        STAGE_WIDTH'(`TM20_EXTENT_LANE.stage_tail_q - `TM20_EXTENT_LANE.stage_head_q) ==
                            STAGE_WIDTH'(`TM20_EXTENT_LANE.closed_q));
                    assume (int'(`TM20_EXTENT_LANE.aborted_unwritten) + int'(`TM20_EXTENT_LANE.write_take) <=
                        int'(`TM20_EXTENT_LANE.closed_q));
                    // An old staged record owns an unready status slot until
                    // write or invalidation (10/60), never a replacement grant.
                    if (live) begin
                        assume (!`TM20_EXTENT_LANE.owner_insert || entry.slot != `TM20_EXTENT_LANE.status_tail_q);
                        a_terminal_staged_position_completes_reservation: assert (!entry.final_cell ||
                            int'(entry.position) + 1 == int'(entry_owner.cells));
                    end
                    a_terminal_close_has_last_reserved_ordinal: assert (!terminal_close ||
                        int'(`TM20_EXTENT_LANE.assembly_position) + 1 == int'(receiver.cells));
                end
                if ($past(rst_n) && (CHECK_GROUP != 133 || $past(`TM20_EXTENT_LANE.stage_head_q == slot)))
                    a_publication_count_matches_final_physical_ordinal: assert (!publishes ||
                        ($past(selected_write && written.final_cell) &&
                         int'(publication.metadata.cells) == int'($past(written.position)) + 1));
                if (CHECK_GROUP == 135 && p == 0)
                    c_legal_second_cell_is_the_published_extent: cover (publishes && publication.metadata.length == 72 &&
                        publication.metadata.cells == 2 && $past(selected_write && written.final_cell && written.position == 1));
            end
            `undef TM20_EXTENT_LANE
        end
    end

    if (CHECK_GROUP inside {8, 9, 10, 12, 13, 14, 16, 18, 23, 38, 53, 60, 61, 62, 72, 73, 117, 118, 119,
                            212}) begin : g_staging_ownership
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_STAGE_LANE dut.rx.g_ingress[p].lane
            localparam int POINTER_WIDTH = $clog2(RX_STAGING_CELLS);
            logic write_from_receiving_frame;
            int invalidated_unwritten, next_closed, next_receive_suffix;

            always_comb begin
                // Only an admitted frame currently assembling may own an
                // unwritten suffix. A draining successor has no such owner.
                write_from_receiving_frame = `TM20_STAGE_LANE.write_take &&
                    !`TM20_STAGE_LANE.service_first_q && !`TM20_STAGE_LANE.drain_q &&
                    `TM20_STAGE_LANE.staged_head.slot == `TM20_STAGE_LANE.receiving_slot_q;
                invalidated_unwritten = 0;
                if (`TM20_STAGE_LANE.abort_mark && !`TM20_STAGE_LANE.service_first_q)
                    invalidated_unwritten = int'(`TM20_STAGE_LANE.receiving_closed_q) -
                        int'(write_from_receiving_frame);

                next_closed = int'(`TM20_STAGE_LANE.closed_q) + int'(`TM20_STAGE_LANE.assembly_close) -
                    int'(`TM20_STAGE_LANE.write_take) - invalidated_unwritten;
                next_receive_suffix = int'(`TM20_STAGE_LANE.receiving_closed_q) +
                    int'(`TM20_STAGE_LANE.assembly_close) - int'(write_from_receiving_frame);
                if (`TM20_STAGE_LANE.abort_mark ||
                    (`TM20_STAGE_LANE.assembly_write && `TM20_STAGE_LANE.head.beat.last))
                    next_receive_suffix = 0;
            end

            if (CHECK_GROUP == 13) begin : g_pointers
                always @(posedge clk) if (history && rst_n)
                    a_pointer_distance_equals_closed: assert (POINTER_WIDTH'(`TM20_STAGE_LANE.stage_tail_q -
                        `TM20_STAGE_LANE.stage_head_q) == POINTER_WIDTH'(`TM20_STAGE_LANE.closed_q));
            end else if (CHECK_GROUP == 9) begin : g_ring
                always @(posedge clk) if (history && rst_n) begin
                    // Apply the independently checked closed-entry service
                    // bound and the exact receive suffix (groups 71 and 10).
                    // Rotation takes only an old completed head (group 24).
                    assume (`TM20_STAGE_LANE.closed_q <= 2);
                    assume (!`TM20_STAGE_LANE.write_take || `TM20_STAGE_LANE.closed_q != 0);
                    assume (`TM20_STAGE_LANE.receiving_closed_q <= `TM20_STAGE_LANE.closed_q &&
                        (`TM20_STAGE_LANE.receiving_live || `TM20_STAGE_LANE.receiving_closed_q == 0));
                    assume (write_from_receiving_frame == (`TM20_STAGE_LANE.write_take &&
                        `TM20_STAGE_LANE.receiving_live && `TM20_STAGE_LANE.receiving_closed_q != 0 &&
                        `TM20_STAGE_LANE.receiving_closed_q == `TM20_STAGE_LANE.closed_q));
                    a_ring_occupancy: assert (POINTER_WIDTH'(`TM20_STAGE_LANE.stage_tail_q -
                        `TM20_STAGE_LANE.stage_head_q) == POINTER_WIDTH'(`TM20_STAGE_LANE.closed_q));
                    a_closed_capacity: assert (int'(`TM20_STAGE_LANE.closed_q) <= RX_STAGING_CELLS);
                    a_disjoint_removals: assert (invalidated_unwritten >= 0 &&
                        invalidated_unwritten + int'(`TM20_STAGE_LANE.write_take) <=
                        int'(`TM20_STAGE_LANE.closed_q));
                    if ($past(rst_n)) begin
                        a_closed_recurrence: assert (int'(`TM20_STAGE_LANE.closed_q) == $past(next_closed));
                        if ($past(!`TM20_STAGE_LANE.write_take &&
                                  int'(`TM20_STAGE_LANE.closed_q) > invalidated_unwritten)) begin
                            a_preserve_old_head: assert (`TM20_STAGE_LANE.staged_head ==
                                                        $past(`TM20_STAGE_LANE.staged_head));
                        end
                    end
                    c_commit_on_abort: cover (`TM20_STAGE_LANE.abort_mark && write_from_receiving_frame);
                    c_write_wrap: cover (`TM20_STAGE_LANE.write_take && `TM20_STAGE_LANE.stage_head_q == '1);
                end
            end else if (CHECK_GROUP inside {8, 10, 38, 53, 60, 61, 62}) begin : g_suffix
                localparam int STATUS_POINTER_WIDTH = $clog2(RX_DISPOSITION_DEPTH);
                int receiving_entries;
                logic receiving_context, contiguous_suffix, live_stage_owners;
                logic ordered_owners, no_retiring_stage_owner, tail_is_complete, receiving_entries_nonfinal;
                wire pending_publication = dut.rx.publication_valid_q &&
                    dut.rx.publication_q.metadata.source == rx_id_t'(p);
                wire [STATUS_POINTER_WIDTH-1:0] publication_distance =
                    `TM20_STAGE_LANE.publish_slot - `TM20_STAGE_LANE.status_head_q;
                wire [STATUS_POINTER_WIDTH-1:0] cleanup_distance =
                    `TM20_STAGE_LANE.cleanup_q.slot - `TM20_STAGE_LANE.status_head_q;
                always_comb begin
                    logic [STATUS_POINTER_WIDTH-1:0] previous_distance;
                    logic previous_final;
                    receiving_context = !`TM20_STAGE_LANE.service_first_q && !`TM20_STAGE_LANE.drain_q;
                    receiving_entries = 0;
                    contiguous_suffix = 1;
                    live_stage_owners = 1;
                    ordered_owners = 1;
                    no_retiring_stage_owner = 1;
                    receiving_entries_nonfinal = 1;
                    previous_distance = '0;
                    previous_final = 0;
                    for (int offset = 0; offset < RX_STAGING_CELLS; offset++) begin
                        logic [POINTER_WIDTH-1:0] address;
                        logic [STATUS_POINTER_WIDTH-1:0] owner_slot, owner_distance;
                        logic same_owner;
                        address = `TM20_STAGE_LANE.stage_head_q + POINTER_WIDTH'(offset);
                        owner_slot = `TM20_STAGE_LANE.stage_metadata[address].slot;
                        owner_distance = owner_slot - `TM20_STAGE_LANE.status_head_q;
                        same_owner = receiving_context && owner_slot == `TM20_STAGE_LANE.receiving_slot_q;
                        if (offset < int'(`TM20_STAGE_LANE.closed_q)) begin
                            live_stage_owners &= int'(owner_distance) < int'(`TM20_STAGE_LANE.status_count_q) &&
                                !`TM20_STAGE_LANE.status_ready_q[owner_slot];
                            if (offset != 0)
                                ordered_owners &= previous_final ? previous_distance < owner_distance :
                                                                   previous_distance == owner_distance;
                            no_retiring_stage_owner &= !(`TM20_STAGE_LANE.cleanup_q.pending &&
                                owner_slot == `TM20_STAGE_LANE.cleanup_q.slot) && !(pending_publication &&
                                owner_slot == `TM20_STAGE_LANE.publish_slot);
                            receiving_entries_nonfinal &= !same_owner ||
                                !`TM20_STAGE_LANE.stage_metadata[address].final_cell;
                            receiving_entries += int'(same_owner);
                            contiguous_suffix &= same_owner == (offset >= int'(`TM20_STAGE_LANE.closed_q) -
                                int'(`TM20_STAGE_LANE.receiving_closed_q));
                            previous_distance = owner_distance;
                            previous_final = `TM20_STAGE_LANE.stage_metadata[address].final_cell;
                        end
                    end
                    tail_is_complete = previous_final;
                end
                always @(posedge clk) if (history && rst_n) begin
                    a_suffix_ring_occupancy: assert (POINTER_WIDTH'(`TM20_STAGE_LANE.stage_tail_q -
                        `TM20_STAGE_LANE.stage_head_q) == POINTER_WIDTH'(`TM20_STAGE_LANE.closed_q));
                    a_suffix_ring_capacity: assert (int'(`TM20_STAGE_LANE.closed_q) <= RX_STAGING_CELLS);
                    a_partial_slot_counts_toward_capacity: assert (int'(`TM20_STAGE_LANE.closed_q) +
                        int'(`TM20_STAGE_LANE.word_q != '0) <= RX_STAGING_CELLS);
                    a_partial_slot_belongs_to_receiver: assert (receiving_context || `TM20_STAGE_LANE.word_q == '0);
                    a_status_ring_capacity: assert (int'(`TM20_STAGE_LANE.status_count_q) <= RX_DISPOSITION_DEPTH);
                    a_status_ring_occupancy: assert (STATUS_POINTER_WIDTH'(`TM20_STAGE_LANE.status_tail_q -
                        `TM20_STAGE_LANE.status_head_q) == STATUS_POINTER_WIDTH'(`TM20_STAGE_LANE.status_count_q));
                    a_stage_owner_status_live: assert (live_stage_owners);
                    a_stage_owners_follow_status_order: assert (ordered_owners);
                    a_reclaim_and_publication_have_no_staged_entries: assert (no_retiring_stage_owner);
                    a_receiving_entries_are_nonfinal: assert (receiving_entries_nonfinal);
                    a_pending_cleanup_status_remains_unready: assert (!`TM20_STAGE_LANE.cleanup_q.pending ||
                        (int'(cleanup_distance) < int'(`TM20_STAGE_LANE.status_count_q) &&
                         !`TM20_STAGE_LANE.status_ready_q[`TM20_STAGE_LANE.cleanup_q.slot] &&
                         (!receiving_context || `TM20_STAGE_LANE.cleanup_q.slot != `TM20_STAGE_LANE.receiving_slot_q)));
                    a_pending_publication_status_remains_unready: assert (!pending_publication ||
                        (int'(publication_distance) < int'(`TM20_STAGE_LANE.status_count_q) &&
                         !`TM20_STAGE_LANE.status_ready_q[`TM20_STAGE_LANE.publish_slot] &&
                         (!receiving_context || `TM20_STAGE_LANE.publish_slot != `TM20_STAGE_LANE.receiving_slot_q)));
                    a_reclaim_and_publication_status_are_distinct: assert (!pending_publication ||
                        !`TM20_STAGE_LANE.cleanup_q.pending ||
                        `TM20_STAGE_LANE.publish_slot != `TM20_STAGE_LANE.cleanup_q.slot);
                    a_receiving_status_is_newest: assert (!receiving_context ||
                        (`TM20_STAGE_LANE.status_count_q != 0 &&
                         `TM20_STAGE_LANE.receiving_slot_q == `TM20_STAGE_LANE.status_tail_q -
                                                           STATUS_POINTER_WIDTH'(1) &&
                         !`TM20_STAGE_LANE.status_ready_q[`TM20_STAGE_LANE.receiving_slot_q]));
                    a_last_staged_entry_is_final_or_receiving: assert (`TM20_STAGE_LANE.closed_q == 0 ||
                        tail_is_complete == (`TM20_STAGE_LANE.receiving_closed_q == 0));
                    a_suffix_within_closed: assert (`TM20_STAGE_LANE.receiving_closed_q <= `TM20_STAGE_LANE.closed_q);
                    a_count_live_receive_owner: assert (int'(`TM20_STAGE_LANE.receiving_closed_q) == receiving_entries);
                    a_receive_owner_suffix_is_contiguous: assert (contiguous_suffix);
                    a_drain_has_no_suffix: assert (!`TM20_STAGE_LANE.drain_q ||
                        `TM20_STAGE_LANE.receiving_closed_q == 0);
                    a_drain_is_discard_only: assert (!`TM20_STAGE_LANE.drain_q ||
                        (!`TM20_STAGE_LANE.assembly_write && !`TM20_STAGE_LANE.abort_mark));
                    if ($past(rst_n)) begin
                        a_suffix_recurrence: assert (int'(`TM20_STAGE_LANE.receiving_closed_q) ==
                                                     $past(next_receive_suffix));
                    end
                    if (CHECK_GROUP == 10) begin
                        c_drain_with_old_write: cover (`TM20_STAGE_LANE.drain_q && `TM20_STAGE_LANE.write_take);
                        c_abort_writes_own_staged_head: cover (`TM20_STAGE_LANE.abort_mark && write_from_receiving_frame);
                    end
                end
                if (CHECK_GROUP inside {8, 38}) begin : g_position
                    for (genvar entry = 0; entry < RX_STAGING_CELLS; entry++) begin : g_entry
                        wire [POINTER_WIDTH-1:0] offset = POINTER_WIDTH'(entry) - `TM20_STAGE_LANE.stage_head_q;
                        int following;
                        assign following = int'(`TM20_STAGE_LANE.closed_q) - int'(offset);
                        always @(posedge clk) if (history && rst_n && following > 0) begin
                            a_live_stage_position_within_profile: assert (
                                int'(`TM20_STAGE_LANE.stage_metadata[entry].position) < FRAME_CELLS);
                            if (following <= int'(`TM20_STAGE_LANE.receiving_closed_q))
                                a_receiving_entry_position_tracks_accepted_prefix: assert (
                                    int'(`TM20_STAGE_LANE.stage_metadata[entry].position) + following ==
                                    int'(`TM20_STAGE_LANE.position_q));
                        end
                    end
                end
                if (CHECK_GROUP == 53) begin : g_published_shape
                    wire [STATUS_POINTER_WIDTH-1:0] receive_slot = `TM20_STAGE_LANE.receiving_slot_q;
                    always @(posedge clk) if (history && rst_n) begin
                        a_grant_installs_legal_frame_shape: assert (!`TM20_STAGE_LANE.owner_insert ||
                            legal_published_shape(int'(`TM20_STAGE_LANE.head.metadata.length),
                                                  `TM20_STAGE_LANE.granted_owner.cells));
                        a_open_receive_retains_frame_shape: assert (!receiving_context ||
                            legal_published_shape(int'(`TM20_STAGE_LANE.status_metadata[receive_slot].length),
                                                  `TM20_STAGE_LANE.owner[receive_slot].cells));
                    end
                    for (genvar entry = 0; entry < RX_STAGING_CELLS; entry++) begin : g_entry
                        wire [POINTER_WIDTH-1:0] offset = POINTER_WIDTH'(entry) - `TM20_STAGE_LANE.stage_head_q;
                        wire [STATUS_POINTER_WIDTH-1:0] owner_slot = `TM20_STAGE_LANE.stage_metadata[entry].slot;
                        always @(posedge clk) if (history && rst_n && int'(offset) < int'(`TM20_STAGE_LANE.closed_q))
                            a_staged_owner_retains_frame_shape: assert (legal_published_shape(
                                int'(`TM20_STAGE_LANE.status_metadata[owner_slot].length),
                                `TM20_STAGE_LANE.owner[owner_slot].cells));
                    end
                end
            end else if (CHECK_GROUP inside {12, 16, 212}) begin : g_drain_isolation
                // Prove the drain transition independently of the reachable
                // membership of the receiving suffix in the staging ring.
                always @(posedge clk) if (history && rst_n) begin
                    if (`TM20_STAGE_LANE.drain_q) begin
                        a_drain_cannot_debit_receiver: assert (!`TM20_STAGE_LANE.same_receive_write);
                        a_drain_cannot_assemble: assert (!`TM20_STAGE_LANE.assembly_write &&
                                                         !`TM20_STAGE_LANE.abort_mark);
                    end
                    if ($past(rst_n && `TM20_STAGE_LANE.drain_q))
                        a_drain_preserves_suffix: assert (`TM20_STAGE_LANE.receiving_closed_q ==
                                                          $past(`TM20_STAGE_LANE.receiving_closed_q));
                end
                if (CHECK_GROUP != 16 || p == 1) begin : g_final_drain_cover
                    always @(posedge clk) if (history && rst_n)
                        c_drain_with_old_final: cover (`TM20_STAGE_LANE.drain_q && `TM20_STAGE_LANE.write_take &&
                                                      `TM20_STAGE_LANE.staged_head.final_cell);
                end
            end else if (CHECK_GROUP == 18) begin : g_physical_mark
                // Count accepted physical writes for the current unfinished
                // chain, including a write on the same edge as its mark.
                staged_cell_t write_owner;
                status_slot_t prefix_slot, updated_slot;
                cell_count_t prefix_writes, updated_writes;
                cell_id_t prefix_first, updated_first;
                logic write_commit, installs_prefix;

                assign write_owner = `TM20_STAGE_LANE.staged_head;
                assign write_commit = `TM20_STAGE_LANE.write_take && ram_write.enable;
                assign installs_prefix = `TM20_STAGE_LANE.abort_mark && updated_writes != 0 &&
                                         `TM20_STAGE_LANE.abort_slot == updated_slot;

                always_comb begin
                    updated_slot = prefix_slot;
                    updated_writes = prefix_writes;
                    updated_first = prefix_first;
                    if (write_commit) begin
                        updated_slot = write_owner.slot;
                        updated_writes = write_owner.final_cell ? '0 : prefix_writes + cell_count_t'(1);
                        if (prefix_writes == 0)
                            updated_first = ram_write.address;
                    end
                end

                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        prefix_slot <= '0;
                        prefix_writes <= '0;
                        prefix_first <= '0;
                    end else begin
                        prefix_slot <= updated_slot;
                        prefix_writes <= installs_prefix ? '0 : updated_writes;
                        prefix_first <= updated_first;
                    end
                end

                always @(posedge clk) if (history && rst_n) begin
                    a_physical_write_on_take: assert (!`TM20_STAGE_LANE.write_take || ram_write.enable);
                    a_single_open_prefix: assert (!write_commit || prefix_writes == 0 || prefix_slot == write_owner.slot);
                    a_write_after_prefix: assert (!write_commit || write_owner.position == prefix_writes);
                    a_prefix_size_within_frame: assert (int'(prefix_writes) < FRAME_CELLS);
                    a_prefix_present_after_write: assert (`TM20_STAGE_LANE.chain_q.present == (prefix_writes != 0));
                    if (prefix_writes != 0) begin
                        a_prefix_keeps_identity: assert (`TM20_STAGE_LANE.chain_q.slot == prefix_slot);
                        a_prefix_keeps_physical_head: assert (`TM20_STAGE_LANE.chain_q.head == prefix_first);
                        a_prefix_matches_physical_count: assert (`TM20_STAGE_LANE.chain_q.assigned == prefix_writes);
                    end
                    if ($past(rst_n && `TM20_STAGE_LANE.abort_mark)) begin
                        a_mark_installs_physical_count: assert (pending[p] && cleanup_remaining[p] ==
                            ($past(installs_prefix) ? $past(updated_writes) : cell_count_t'(0)));
                        a_mark_installs_physical_head: assert (!$past(installs_prefix) ||
                                                               cleanup_head[p] == $past(updated_first));
                    end
                    c_mark_includes_this_write: cover (installs_prefix && write_commit && !write_owner.final_cell);
                    c_mark_with_no_writes: cover (`TM20_STAGE_LANE.abort_mark && !installs_prefix);
                end
            end else if (CHECK_GROUP inside {117, 118, 119}) begin : g_chain_publication
                wire wrote = ram_write.enable && dut.rx.write_grant.ingress == rx_id_t'(p);
                wire staged_cell_t written = `TM20_STAGE_LANE.staged_head;
                wire final_write = wrote && written.final_cell;
                wire cell_id_t write_head = written.position == 0 ? ram_write.address : `TM20_STAGE_LANE.chain_q.head;
                wire publishes = publication.present && publication.metadata.source == rx_id_t'(p);
                always @(posedge clk) if (history && rst_n && $past(rst_n)) begin
                    a_publication_preserves_written_head: assert (!publishes ||
                        ($past(final_write) && publication.metadata.first_cell == $past(write_head)));
                    if (CHECK_GROUP == 119 && p == 0)
                        c_legal_publication_keeps_written_head: cover (publishes && publication.metadata.length == 64 &&
                            $past(final_write && written.position == 0) && publication.metadata.first_cell == $past(write_head));
                end
            end else if (CHECK_GROUP inside {23, 72, 73}) begin : g_stage_arrivals
                localparam int BEATS_PER_CELL = CELL_W / DATA_W;
                logic [6:0] previous_closures, previous_terminals;
                wire closes_cell = `TM20_STAGE_LANE.assembly_close;
                wire closes_frame = closes_cell && `TM20_STAGE_LANE.head.beat.last;

                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        previous_closures <= '0;
                        previous_terminals <= '0;
                    end else begin
                        previous_closures <= {previous_closures[5:0], closes_cell};
                        previous_terminals <= {previous_terminals[5:0], closes_frame};
                    end
                end

                for (genvar delay = 0; delay < 7; delay++) begin : g_spacing
                    always @(posedge clk) if (history && rst_n) begin
                        // A closure clears the word index. Each intervening
                        // edge can advance it by at most one accepted word.
                        a_recent_closure_limits_word: assert (!previous_closures[delay] ||
                            int'(`TM20_STAGE_LANE.word_q) <= delay);
                        a_terminal_is_closure: assert (!previous_terminals[delay] || previous_closures[delay]);
                    end
                end
                always @(posedge clk) if (history && rst_n) begin
                    a_first_cell_has_minimum_bytes: assert (!(`TM20_STAGE_LANE.receiving_live &&
                        `TM20_STAGE_LANE.position_q == 0) || int'(`TM20_STAGE_LANE.bytes_left_q) +
                        (DATA_W / 8) * int'(`TM20_STAGE_LANE.word_q) >= MIN_FRAME_BYTES);
                    a_first_cell_closes_on_eighth_word: assert (!closes_cell || `TM20_STAGE_LANE.assembly_position != 0 ||
                        int'(`TM20_STAGE_LANE.assembly_word) == BEATS_PER_CELL - 1);
                    a_recent_frame_end_starts_first_cell: assert (!(|previous_terminals) ||
                        `TM20_STAGE_LANE.position_q == 0);
                    a_recent_frame_end_blocks_close: assert (!(|previous_terminals) || !closes_cell);
                    a_nonfinal_needs_eight_edges: assert (!(closes_cell && !closes_frame) || previous_closures == 0);
                    a_recent_terminal_is_unique: assert ($onehot0(previous_terminals));
                    a_recent_nonfinal_is_unique: assert ($onehot0(previous_closures & ~previous_terminals));
                    a_two_closures_per_eight_edges: assert ($countones({previous_closures, closes_cell}) <= 2);
                    if (CHECK_GROUP == 23)
                        c_adjacent_closures: cover (previous_closures[0] && closes_cell);
                    else if (p == 0)
                        c_complete_first_cell: cover (closes_cell && `TM20_STAGE_LANE.assembly_position == 0);
                end
            end else begin : g_status_fifo
                localparam int STATUS_POINTER_WIDTH = $clog2(RX_DISPOSITION_DEPTH);
                logic old_head_ready;
                int next_status_count;
                assign old_head_ready = `TM20_STAGE_LANE.status_count_q != 0 &&
                    `TM20_STAGE_LANE.status_ready_q[`TM20_STAGE_LANE.status_head_q];
                assign next_status_count = int'(`TM20_STAGE_LANE.status_count_q) +
                    int'(`TM20_STAGE_LANE.status_insert) - int'(`TM20_STAGE_LANE.status_pop);
                always @(posedge clk) if (history && rst_n) begin
                    a_status_capacity: assert (int'(`TM20_STAGE_LANE.status_count_q) <= RX_DISPOSITION_DEPTH);
                    a_status_pointer_distance: assert (STATUS_POINTER_WIDTH'(`TM20_STAGE_LANE.status_tail_q -
                        `TM20_STAGE_LANE.status_head_q) == STATUS_POINTER_WIDTH'(`TM20_STAGE_LANE.status_count_q));
                    a_status_pops_only_old_ready_head: assert (`TM20_STAGE_LANE.status_pop == (active && old_head_ready));
                    a_status_insert_has_space: assert (!`TM20_STAGE_LANE.status_insert ||
                        int'(`TM20_STAGE_LANE.status_count_q) < RX_DISPOSITION_DEPTH || `TM20_STAGE_LANE.status_pop);
                    if ($past(rst_n)) begin
                        a_status_count_transition: assert (int'(`TM20_STAGE_LANE.status_count_q) ==
                                                           $past(next_status_count));
                        a_status_head_transition: assert (`TM20_STAGE_LANE.status_head_q ==
                            $past(`TM20_STAGE_LANE.status_head_q + STATUS_POINTER_WIDTH'(`TM20_STAGE_LANE.status_pop)));
                        a_status_tail_transition: assert (`TM20_STAGE_LANE.status_tail_q ==
                            $past(`TM20_STAGE_LANE.status_tail_q + STATUS_POINTER_WIDTH'(`TM20_STAGE_LANE.status_insert)));
                    end
                    c_status_wrap: cover (`TM20_STAGE_LANE.status_insert && `TM20_STAGE_LANE.status_tail_q == '1);
                end
            end
            `undef TM20_STAGE_LANE
        end
    end

    if (CHECK_GROUP == 53) begin : g_publication_shape
        always @(posedge clk) if (history && rst_n) begin
            a_final_record_carries_legal_shape: assert (!dut.rx.final_record.present ||
                legal_published_shape(int'(dut.rx.final_record.metadata.length), dut.rx.final_record.metadata.cells));
            a_publication_keeps_legal_shape: assert (!dut.rx.publication_valid_q ||
                legal_published_shape(int'(dut.rx.publication_q.metadata.length), dut.rx.publication_q.metadata.cells));
        end
    end

    if (CHECK_GROUP inside {50, 57}) begin : g_physical_prefix_witness
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        localparam bit PREFIX = CHECK_GROUP == 50;
        logic [1:0] startup = 0;
        logic [4:0] sent;
        wire rx_id_t source_lane = rx_id_t'(witness);
        ingress_t source;

        always_comb begin
            source = '0;
            if (active && sent < (PREFIX ? 17 : 9)) begin
                source.valid = 1;
                source.metadata.length = PREFIX ? 16'd144 : 16'd64;
                source.beat.keep = 8'hff;
                // The prefix case appends on the mark edge. The empty case
                // pairs a well-formed final cell with the next early TLAST.
                source.beat.last = PREFIX ? sent == 16 : sent >= 7;
            end
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy && ram_data == '0 && egress_ready == '0);
            assume (witness == desc_id_t'(source_lane));
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                sent <= '0;
            else if (source.valid && ingress_ready[source_lane])
                sent <= sent + 1'b1;
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_source_lane
            always @(posedge clk) assume (ingress[p] == (source_lane == rx_id_t'(p) ? source : ingress_t'('0)));
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_static_queue
            always @(posedge clk) assume (policy[q] == STATIC_POLICY);
        end
    end

    if (CHECK_GROUP inside {8, 38, 50, 57}) begin : g_receiving_physical_count
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_RECEIVE_LANE dut.rx.g_ingress[p].lane
            cell_count_t accepted_writes;
            cell_id_t first_accepted_address, prior_accepted_address;
            wire receiving = !`TM20_RECEIVE_LANE.service_first_q && !`TM20_RECEIVE_LANE.drain_q;
            wire wrote = ram_write.enable && dut.rx.write_grant.ingress == rx_id_t'(p);
            wire wrote_receiving = wrote && receiving &&
                `TM20_RECEIVE_LANE.staged_head.slot == `TM20_RECEIVE_LANE.receiving_slot_q;
            wire current_chain = `TM20_RECEIVE_LANE.chain_q.present &&
                `TM20_RECEIVE_LANE.chain_q.slot == `TM20_RECEIVE_LANE.receiving_slot_q;
            wire closed_frame = `TM20_RECEIVE_LANE.assembly_write && `TM20_RECEIVE_LANE.head.beat.last;
            wire cell_count_t on_mark = receiving ? accepted_writes + cell_count_t'(wrote_receiving) : '0;
            wire cell_id_t head_on_mark = accepted_writes != 0 ? first_accepted_address : ram_write.address;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    accepted_writes <= '0;
                else if (mark[p] || closed_frame)
                    accepted_writes <= '0;
                else if (wrote_receiving)
                    accepted_writes <= accepted_writes + cell_count_t'(1);
            end
            always @(posedge clk) if (wrote_receiving) begin
                prior_accepted_address <= ram_write.address;
                if (accepted_writes == 0)
                    first_accepted_address <= ram_write.address;
            end
            if (CHECK_GROUP inside {50, 57}) begin : g_marked_prefix_witness
                logic watched_mark;
                cell_count_t marked_writes, reclaimed;
                wire selected = dut.cleanup_present && dut.rx.cleanup_grant.ingress == rx_id_t'(p);
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        watched_mark <= 0;
                        marked_writes <= '0;
                        reclaimed <= '0;
                    end else if (mark[p]) begin
                        watched_mark <= 1;
                        marked_writes <= on_mark;
                        reclaimed <= '0;
                    end else if (selected) begin
                        if (dut.cleanup_done)
                            watched_mark <= 0;
                        if (dut.cleanup_has_cell)
                            reclaimed <= reclaimed + 1'b1;
                    end
                end
                always @(posedge clk) if (history && rst_n && watched_mark && selected && dut.cleanup_done) begin
                    if (CHECK_GROUP == 50)
                        c_marked_multicell_prefix_finishes: cover (marked_writes >= 2 && dut.cleanup_has_cell &&
                            int'(reclaimed) + 1 == int'(marked_writes));
                    else
                        c_empty_mark_finishes_without_cell_return: cover (marked_writes == 0 && !dut.cleanup_has_cell);
                end
            end
            always @(posedge clk) if (history && rst_n) begin
                if (CHECK_GROUP inside {8, 38}) begin
                    a_write_reaches_physical_ram: assert (wrote == `TM20_RECEIVE_LANE.write_take);
                    a_materialized_chain_count_within_profile: assert (
                        int'(`TM20_RECEIVE_LANE.chain_q.assigned) <= FRAME_CELLS &&
                        int'(`TM20_RECEIVE_LANE.chain_after_write.assigned) <= FRAME_CELLS);
                    a_cleanup_counter_within_profile: assert (int'(cleanup_remaining[p]) <= FRAME_CELLS);
                    a_other_open_chain_has_staged_successor: assert (!`TM20_RECEIVE_LANE.chain_q.present ||
                        (receiving && current_chain) || (`TM20_RECEIVE_LANE.closed_q != 0 &&
                        `TM20_RECEIVE_LANE.staged_head.slot == `TM20_RECEIVE_LANE.chain_q.slot));
                    a_open_receiving_chain_has_no_older_staged_entries: assert (!receiving || !current_chain ||
                        `TM20_RECEIVE_LANE.closed_q == `TM20_RECEIVE_LANE.receiving_closed_q);
                    if (receiving) begin
                        a_receive_physical_prefix_plus_suffix: assert (
                            int'(accepted_writes) + int'(`TM20_RECEIVE_LANE.receiving_closed_q) ==
                            int'(`TM20_RECEIVE_LANE.position_q));
                        a_receiving_chain_tracks_physical_writes: assert (
                            current_chain == (accepted_writes != 0) &&
                            (!current_chain || `TM20_RECEIVE_LANE.chain_q.assigned == accepted_writes));
                        a_receiving_chain_head_is_first_write: assert (!current_chain ||
                            `TM20_RECEIVE_LANE.chain_q.head == first_accepted_address);
                        a_receiving_chain_tail_is_prior_write: assert (!current_chain ||
                            `TM20_RECEIVE_LANE.chain_q.tail == prior_accepted_address);
                    end else
                        a_new_receive_has_no_accepted_writes: assert (accepted_writes == 0);
                    if ($past(rst_n && mark[p])) begin
                        a_mark_installs_physical_receiving_count: assert (
                            pending[p] && cleanup_remaining[p] == $past(on_mark));
                        a_mark_installs_first_physical_address: assert ($past(on_mark) == 0 ||
                            cleanup_head[p] == $past(head_on_mark));
                    end
                    if (wrote_receiving) begin
                        a_link_installed_after_first_write: assert (
                            dut.pooled.system.link_append.enable == (accepted_writes != 0));
                        a_committed_link_preserves_physical_write_order: assert (accepted_writes == 0 ||
                            (dut.pooled.system.link_append.predecessor == prior_accepted_address &&
                             dut.pooled.system.link_append.successor == ram_write.address));
                    end
                end
                if (CHECK_GROUP != 57)
                    c_mark_after_accept: cover (mark[p] && wrote_receiving && accepted_writes != 0);
                if (CHECK_GROUP != 50)
                    c_empty_mark_with_other_write: cover (mark[p] && !receiving && wrote);
            end
            `undef TM20_RECEIVE_LANE
        end
    end

    if (CHECK_GROUP inside {8, 23, 38, 46, 72, 73}) begin : g_stage_position_range
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_RANGE_LANE dut.rx.g_ingress[p].lane
            localparam int STAGE_INDEX_WIDTH = $clog2(RX_STAGING_CELLS);
            wire receiving = !`TM20_RANGE_LANE.service_first_q && !`TM20_RANGE_LANE.drain_q;
            wire assembled = `TM20_RANGE_LANE.assembly_write;
            wire closes = `TM20_RANGE_LANE.assembly_close;
            wire [STAGE_INDEX_WIDTH-1:0] destination = `TM20_RANGE_LANE.stage_tail_q;
            int remaining, used, position, header_length;
            assign remaining = int'(`TM20_RANGE_LANE.bytes_left_q);
            assign used = 64 * int'(`TM20_RANGE_LANE.position_q) + 8 * int'(`TM20_RANGE_LANE.word_q);
            assign position = int'(`TM20_RANGE_LANE.assembly_position);
            assign header_length = int'(`TM20_RANGE_LANE.head.metadata.length);

            always @(posedge clk) if (history && rst_n) begin
                a_first_assembled_word_has_legal_length: assert (!assembled ||
                    !`TM20_RANGE_LANE.service_first_q || header_length inside { [MIN_FRAME_BYTES:MAX_FRAME_BYTES] });
                // A non-final assembled beat moves eight bytes from the
                // remaining count into the word/cell position.
                a_receiving_length_budget: assert (!receiving ||
                    (remaining > 0 && used + remaining <= MAX_FRAME_BYTES));
                a_empty_receive_position: assert (receiving || used == 0);
                a_staged_position_within_profile: assert (!closes || position < FRAME_CELLS);
                if ($past(rst_n && closes))
                    a_stored_stage_position_within_profile: assert (
                        int'(`TM20_RANGE_LANE.stage_metadata[$past(destination)].position) < FRAME_CELLS);
                if (CHECK_GROUP == 46)
                    c_maximum_staged_position: cover (closes && position == FRAME_CELLS - 1);
            end
            `undef TM20_RANGE_LANE
        end
    end

    if (CHECK_GROUP == 29) begin : g_assembly_position
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_ASSEMBLY_LANE dut.rx.g_ingress[p].lane
            localparam int BEATS_PER_CELL = CELL_W / DATA_W;
            localparam int WORD_WIDTH = $clog2(BEATS_PER_CELL);
            localparam int POINTER_WIDTH = $clog2(RX_STAGING_CELLS);
            logic [WORD_WIDTH-1:0] word_no;
            cell_count_t cell_no;
            wire accepted = `TM20_ASSEMBLY_LANE.assembly_write;
            wire last = `TM20_ASSEMBLY_LANE.head.beat.last;
            wire closes = accepted && (last || word_no == WORD_WIDTH'(BEATS_PER_CELL-1));
            wire [POINTER_WIDTH-1:0] stage_address = `TM20_ASSEMBLY_LANE.stage_tail_q;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    word_no <= '0;
                    cell_no <= '0;
                end else if (mark[p] || (accepted && last)) begin
                    word_no <= '0;
                    cell_no <= '0;
                end else if (accepted) begin
                    word_no <= closes ? '0 : word_no + 1'b1;
                    if (closes)
                        cell_no <= cell_no + cell_count_t'(1);
                end
            end

            always @(posedge clk) if (history && rst_n) begin
                a_position_registers_track_accepted_words: assert (`TM20_ASSEMBLY_LANE.word_q == word_no &&
                    `TM20_ASSEMBLY_LANE.position_q == cell_no);
                a_fresh_or_draining_context_has_no_partial_cell: assert (
                    !(`TM20_ASSEMBLY_LANE.service_first_q || `TM20_ASSEMBLY_LANE.drain_q) ||
                    (word_no == 0 && cell_no == 0));
                a_word_from_accepted_assembly: assert (`TM20_ASSEMBLY_LANE.assembly_word == word_no);
                a_cell_from_accepted_assembly: assert (`TM20_ASSEMBLY_LANE.assembly_position == cell_no);
                a_assembly_closes_on_frame_or_cell_boundary: assert (`TM20_ASSEMBLY_LANE.assembly_close == closes);
                if ($past(rst_n && closes)) begin
                    a_closed_stage_records_position: assert (
                        `TM20_ASSEMBLY_LANE.stage_metadata[$past(stage_address)].position == $past(cell_no));
                    a_closed_stage_records_last: assert (
                        `TM20_ASSEMBLY_LANE.stage_metadata[$past(stage_address)].final_cell == $past(last));
                end
                c_partial_final_cell_after_full_cell: cover (closes && last &&
                    word_no < WORD_WIDTH'(BEATS_PER_CELL-1) && cell_no != 0);
            end
            `undef TM20_ASSEMBLY_LANE
        end
    end

    if (CHECK_GROUP == 28) begin : g_abort_installation
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_MARK_LANE dut.rx.g_ingress[p].lane
            wire wrote = ram_write.enable && dut.rx.write_grant.ingress == rx_id_t'(p);
            wire staged_cell_t written = `TM20_MARK_LANE.staged_head;
            wire status_slot_t live_slot = wrote ? written.slot : `TM20_MARK_LANE.chain_q.slot;
            wire new_prefix = wrote && !written.final_cell;
            wire live_prefix = wrote ? new_prefix : `TM20_MARK_LANE.chain_q.present;
            wire moved = mark[p] && live_prefix && live_slot == `TM20_MARK_LANE.abort_slot;
            wire cell_id_t first_address = wrote && written.position == 0 ?
                ram_write.address : `TM20_MARK_LANE.chain_q.head;
            wire cell_count_t length = wrote ? written.position + cell_count_t'(1) :
                `TM20_MARK_LANE.chain_q.assigned;

            always @(posedge clk) if (history && rst_n) begin
                a_physical_write_matches_lane: assert (wrote == `TM20_MARK_LANE.write_take);
                if ($past(rst_n && mark[p])) begin
                    a_mark_installs_selected_prefix: assert (pending[p] &&
                        cleanup_remaining[p] == ($past(moved) ? $past(length) : cell_count_t'(0)));
                    a_mark_keeps_prefix_first_address: assert (!$past(moved) ||
                        cleanup_head[p] == $past(first_address));
                    a_mark_preserves_other_prefix: assert (`TM20_MARK_LANE.chain_q.present ==
                        $past(live_prefix && !moved));
                end
                c_move_same_edge_write: cover (moved && wrote);
                c_zero_prefix_preserves_other: cover (mark[p] && live_prefix && !moved);
            end
            `undef TM20_MARK_LANE
        end
    end

    if (CHECK_GROUP inside {8, 27, 207, 208}) begin : g_abort_reservation
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_ABORT_LANE dut.rx.g_ingress[p].lane
            logic granted, receiving;
            receive_owner_t grant_record, reservation, expected_abort_owner;
            wire accepted_last = `TM20_ABORT_LANE.assembly_write && `TM20_ABORT_LANE.head.beat.last;
            wire status_slot_t receive_slot = `TM20_ABORT_LANE.receiving_slot_q;

            always_comb begin
                granted = 0;
                grant_record = '0;
                for (int rank = 0; rank < N_RX; rank++) begin
                    if (dut.reserve_commit[rank] && decision[rank].ingress == rx_id_t'(p)) begin
                        granted = 1;
                        grant_record |= receive_owner_t'{desc: dut.grant_desc[rank], qid: dut.reserve_qid[rank],
                                                         cells: dut.reserve_cells[rank]};
                    end
                end
            end
            assign expected_abort_owner = granted ? grant_record : reservation;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    receiving <= 0;
                    reservation <= '0;
                end else begin
                    if (mark[p] || accepted_last)
                        receiving <= 0;
                    else if (granted)
                        receiving <= 1;
                    if (granted)
                        reservation <= grant_record;
                end
            end

            always @(posedge clk) if (history && rst_n) begin
                a_receive_reservation_live: assert (receiving == `TM20_ABORT_LANE.receiving_live);
                a_receive_keeps_original_reservation: assert (!receiving ||
                    `TM20_ABORT_LANE.owner[receive_slot] == reservation);
                a_mark_has_original_reservation: assert (!mark[p] || ((receiving ^ granted) &&
                    `TM20_ABORT_LANE.abort_owner == expected_abort_owner));
                if ($past(rst_n && mark[p]))
                    a_mark_installs_original_reservation: assert (pending[p] &&
                        `TM20_ABORT_LANE.cleanup_q.owner == $past(expected_abort_owner));
                if (CHECK_GROUP inside {8, 27}) begin
                    c_grant_and_mark: cover (granted && mark[p]);
                    c_mark_after_prior_reservation: cover (receiving && mark[p]);
                end else if (CHECK_GROUP == 208 && p == 0) begin
                    c_neighbor_keeps_mark_reservation: cover ($past(rst_n && granted && mark[p]) && pending[p] &&
                        `TM20_ABORT_LANE.cleanup_q.owner == $past(expected_abort_owner));
                end
            end
            `undef TM20_ABORT_LANE
        end
    end

    if (CHECK_GROUP == 48) begin : g_small_status_pressure
        // Use the frozen production predicates with an unconstrained legal
        // source. A failed bounded cover cannot justify excluding a bin.
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_STATUS_LANE dut.rx.g_ingress[p].lane
            wire full = int'(`TM20_STATUS_LANE.status_count_q) == RX_DISPOSITION_DEPTH;
            wire waiting_header = `TM20_STATUS_LANE.capture_count_q != 0 &&
                `TM20_STATUS_LANE.service_first_q && !`TM20_STATUS_LANE.drain_q && !pending[p];
            always @(posedge clk) if (history && active) begin
                c_depth_five_insertion: cover (int'(`TM20_STATUS_LANE.status_count_q) == 5 &&
                    `TM20_STATUS_LANE.status_insert);
                c_full_hold: cover (full && waiting_header && !`TM20_STATUS_LANE.status_insert &&
                    !`TM20_STATUS_LANE.status_pop && !`TM20_STATUS_LANE.service_pop);
                c_full_exchange: cover (full && `TM20_STATUS_LANE.status_insert && `TM20_STATUS_LANE.status_pop);
            end
            `undef TM20_STATUS_LANE
        end
    end

    if (CHECK_GROUP inside {140, 141} && PROFILE == SMALL) begin : g_small_unready_roles
        localparam int STAGE_WIDTH = $clog2(RX_STAGING_CELLS);
        wire status_slot_t tracked_slot = status_slot_t'(witness);
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_ROLE_LANE dut.rx.g_ingress[p].lane
            wire status_slot_t distance = tracked_slot - `TM20_ROLE_LANE.status_head_q;
            wire unready = int'(distance) < int'(`TM20_ROLE_LANE.status_count_q) &&
                !`TM20_ROLE_LANE.status_ready_q[tracked_slot];
            wire receiving = `TM20_ROLE_LANE.receiving_live && `TM20_ROLE_LANE.receiving_slot_q == tracked_slot;
            wire cleanup = `TM20_ROLE_LANE.cleanup_q.pending && `TM20_ROLE_LANE.cleanup_q.slot == tracked_slot;
            wire publishing = dut.rx.publication_valid_q && dut.rx.publication_q.metadata.source == rx_id_t'(p) &&
                dut.rx.publication_slot_q == tracked_slot;
            logic [RX_STAGING_CELLS-1:0] final_stage;
            wire status_slot_t younger = `TM20_ROLE_LANE.status_tail_q - tracked_slot - status_slot_t'(1);
            wire first_in_rotation = dut.rx.write_cursor_q == rx_id_t'(p);
            wire offered = dut.rx.write_grant.present;
            wire selected = offered && dut.rx.write_grant.ingress == rx_id_t'(p);
            wire closes = `TM20_ROLE_LANE.assembly_close && `TM20_ROLE_LANE.head.beat.last;
            wire tracked_insert = `TM20_ROLE_LANE.status_insert && `TM20_ROLE_LANE.status_tail_q == tracked_slot;
            for (genvar cell_index = 0; cell_index < RX_STAGING_CELLS; cell_index++) begin : g_stage_entry
                wire [STAGE_WIDTH-1:0] offset = STAGE_WIDTH'(cell_index) - `TM20_ROLE_LANE.stage_head_q;
                assign final_stage[cell_index] =
                    int'(offset) < int'(`TM20_ROLE_LANE.closed_q) &&
                    `TM20_ROLE_LANE.stage_metadata[cell_index].final_cell &&
                    `TM20_ROLE_LANE.stage_metadata[cell_index].slot == tracked_slot;
                // The receive suffix is nonfinal (group 10), and the
                // aborted unwritten entries are removed from that suffix.
                always @(posedge clk) if (history && rst_n && final_stage[cell_index])
                    assume (int'(offset) < int'(`TM20_ROLE_LANE.closed_q) -
                        int'(`TM20_ROLE_LANE.aborted_unwritten));
                if (CHECK_GROUP == 141) begin : g_budget
                    always @(posedge clk) if (history && rst_n && final_stage[cell_index])
                        a_staged_status_younger_budget: assert (int'(younger) + 2 * (int'(offset) + 1) -
                            int'(first_in_rotation) <= 4);
                end
            end
            always @(posedge clk) if (history && rst_n) begin
                // Groups 9, 10 and 60 establish these old ring and receive facts.
                assume (int'(`TM20_ROLE_LANE.status_count_q) <= RX_DISPOSITION_DEPTH);
                assume (status_slot_t'(`TM20_ROLE_LANE.status_tail_q - `TM20_ROLE_LANE.status_head_q) ==
                    status_slot_t'(`TM20_ROLE_LANE.status_count_q));
                assume (int'(`TM20_ROLE_LANE.closed_q) <= RX_STAGING_CELLS);
                assume (STAGE_WIDTH'(`TM20_ROLE_LANE.stage_tail_q - `TM20_ROLE_LANE.stage_head_q) ==
                    STAGE_WIDTH'(`TM20_ROLE_LANE.closed_q));
                assume (!`TM20_ROLE_LANE.write_take || `TM20_ROLE_LANE.closed_q != 0);
                assume (`TM20_ROLE_LANE.aborted_unwritten <= `TM20_ROLE_LANE.closed_after_write);
                assume (!`TM20_ROLE_LANE.cleanup_q.pending || !`TM20_ROLE_LANE.receiving_live);
                if (CHECK_GROUP == 140) begin
                    a_every_unready_slot_has_its_live_role: assert (unready == (receiving || cleanup || publishing || |final_stage));
                    a_unready_roles_are_exclusive: assert ($onehot0({receiving, cleanup, publishing, final_stage}));
                end else begin
                    // Group 140 discharges the unready roles. Group 10 proves the
                    // newest receiver and the ordered nonfinal receive suffix.
                    assume (unready == (receiving || cleanup || publishing || |final_stage));
                    assume ($onehot0({receiving, cleanup, publishing, final_stage}));
                    // Admission projects only eligible first headers to this lane.
                    assume (!receiving || younger == '0);
                    assume (!`TM20_ROLE_LANE.receiving_live || !`TM20_ROLE_LANE.status_insert);
                    assume (!`TM20_ROLE_LANE.cleanup_q.pending || !`TM20_ROLE_LANE.status_insert);
                    assume (!`TM20_ROLE_LANE.status_insert || active);
                    assume (!closes || `TM20_ROLE_LANE.receiving_live);
                    assume (!`TM20_ROLE_LANE.abort_mark || `TM20_ROLE_LANE.receiving_live || `TM20_ROLE_LANE.owner_insert);
                    assume (!tracked_insert || !unready);
                    // Group 24 and the conditional small stage-service bound.
                    assume (int'(`TM20_ROLE_LANE.stage_used) <= 2);
                    assume (offered == (active && (dut.rx.g_ingress[0].lane.closed_q != 0 ||
                        dut.rx.g_ingress[1].lane.closed_q != 0)));
                    assume (!offered || dut.write_accept);
                    assume (`TM20_ROLE_LANE.write_take == selected);
                    assume (!active || `TM20_ROLE_LANE.closed_q == 0 || !first_in_rotation || selected);
                    if ($past(rst_n))
                        assume (dut.rx.write_cursor_q == ($past(offered) ? $past(dut.rx.write_grant.ingress) +
                            rx_id_t'(1) : $past(dut.rx.write_cursor_q)));
                    a_cleanup_status_has_no_younger_admission: assert (!cleanup || younger == '0);
                    a_registered_publication_younger_budget: assert (!publishing || int'(younger) <= 4);
                    a_oldest_unready_leaves_status_room: assert (!unready || distance != 0 ||
                        int'(`TM20_ROLE_LANE.status_count_q) <= 5);
                end
            end
            `undef TM20_ROLE_LANE
        end
    end

    if (CHECK_GROUP == 139 && PROFILE == SMALL) begin : g_small_final_stage_service
        localparam int INDEX_WIDTH = $clog2(RX_STAGING_CELLS);
        wire [INDEX_WIDTH-1:0] entry = INDEX_WIDTH'(witness);
        wire offered = dut.rx.write_grant.present;
        wire rx_id_t cursor = dut.rx.write_cursor_q;
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_AGE_LANE dut.rx.g_ingress[p].lane
            wire selected = offered && dut.rx.write_grant.ingress == rx_id_t'(p);
            wire first_in_rotation = cursor == rx_id_t'(p);
            wire [INDEX_WIDTH-1:0] offset = entry - `TM20_AGE_LANE.stage_head_q;
            wire [2:0] closed = `TM20_AGE_LANE.closed_q;
            wire [2:0] discarded = `TM20_AGE_LANE.aborted_unwritten;
            wire takes = `TM20_AGE_LANE.write_take;
            wire inserted = `TM20_AGE_LANE.assembly_close && `TM20_AGE_LANE.head.beat.last &&
                `TM20_AGE_LANE.stage_tail_q == entry;
            wire removed = takes && offset == '0;
            logic watched;
            logic [2:0] age;
            status_slot_t status_slot;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    watched <= 0;
                    age <= '0;
                end else if (inserted) begin
                    watched <= 1;
                    age <= '0;
                end else if (removed) begin
                    watched <= 0;
                    age <= '0;
                end else if (watched && active) begin
                    age <= age + 3'd1;
                end
            end
            always @(posedge clk) if (inserted)
                status_slot <= `TM20_AGE_LANE.serviced_slot;

            always @(posedge clk) if (history && rst_n) begin
                // Each remaining old cell consumes at most two active edges.
                // Priority on this lane saves one edge from the remaining budget.
                // Group 24 and the remaining physical acceptance condition.
                assume (offered == (active && (dut.rx.g_ingress[0].lane.closed_q != 0 ||
                    dut.rx.g_ingress[1].lane.closed_q != 0)));
                assume (!offered || dut.write_accept);
                assume (takes == selected);
                assume (!active || closed == 0 || !first_in_rotation || selected);
                if ($past(rst_n))
                    assume (cursor == ($past(offered) ?
                        $past(dut.rx.write_grant.ingress) + rx_id_t'(1) : $past(cursor)));
                // Conditional small occupancy and groups 9/10 ring geometry.
                assume (closed <= 2 && int'(`TM20_AGE_LANE.stage_used) <= 2);
                assume (INDEX_WIDTH'(`TM20_AGE_LANE.stage_tail_q - `TM20_AGE_LANE.stage_head_q) == INDEX_WIDTH'(closed));
                assume (int'(discarded) <= int'(closed) - int'(takes));
                // The aborted suffix contains only entries of the current
                // uncompleted receive owner (10); every such entry is nonfinal.
                assume (int'(offset) >= closed || !`TM20_AGE_LANE.stage_metadata[entry].final_cell ||
                    int'(offset) < int'(closed) - int'(discarded));
                a_final_cell_keeps_its_old_stage_slot: assert (!watched || (int'(offset) < closed &&
                    `TM20_AGE_LANE.stage_metadata[entry].final_cell &&
                    `TM20_AGE_LANE.stage_metadata[entry].slot == status_slot));
                a_final_cell_stage_service_budget: assert (!watched ||
                    int'(age) + (2 * (int'(offset) + 1)) - int'(first_in_rotation) <= 4);
                a_final_write_enters_registered_publication: assert (
                    !$past(rst_n && watched && removed) ||
                    (dut.rx.publication_valid_q && dut.rx.publication_q.metadata.source == rx_id_t'(p) &&
                     dut.rx.publication_slot_q == $past(status_slot)));
                c_final_cell_advances_to_publication: cover (watched && removed && age != 0);
            end
            `undef TM20_AGE_LANE
        end
    end

    if (CHECK_GROUP == 142 && PROFILE == SMALL) begin : g_small_status_capacity_bound
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_BOUND_LANE dut.rx.g_ingress[p].lane
            wire [31:0] count = 32'(`TM20_BOUND_LANE.status_count_q);
            wire head_ready = count != 0 && `TM20_BOUND_LANE.status_ready_q[`TM20_BOUND_LANE.status_head_q];
            always @(posedge clk) if (history && rst_n) begin
                // Status FIFO recurrence and active old-head service (group 14).
                assume (`TM20_BOUND_LANE.status_pop == (active && head_ready));
                assume (!`TM20_BOUND_LANE.status_insert || active);
                // Group 141 is universal in the slot. Take its instance at
                // the old head, which may change on every edge.
                assume (count == 0 || head_ready || count <= 5);
                a_small_status_occupancy_at_most_six: assert (count <= 6);
            end
            `undef TM20_BOUND_LANE
        end
    end

    if (CHECK_GROUP == 143 && PROFILE == SMALL) begin : g_small_integer_free_credit
        localparam int MAX_RESERVED_FREE = N_RX * (FRAME_CELLS + RX_STAGING_CELLS);
        always @(posedge clk) if (history && rst_n && initialized) begin
            // Small integer held-credit conservation bounds U. The reserved
            // projection bounds R and equates it to the widened lane sum.
            assume (int'(unreserved) <= N_CELL && int'(reserved_free) <= MAX_RESERVED_FREE);
            a_free_sum_fits_stored_width: assert (int'(unreserved) + int'(reserved_free) < (1 << CELL_COUNT_W));
            a_advertised_free_is_integer_credit_sum: assert (int'(free_cells) ==
                int'(unreserved) + int'(reserved_free));
        end
    end

    if (CHECK_GROUP == 24) begin : g_stage_grant_cadence
        logic [N_RX-1:0] completed_heads;
        wire offered = dut.rx.write_grant.present;
        wire rx_id_t cursor = dut.rx.write_cursor_q;
        wire rx_id_t grant_lane = dut.rx.write_grant.ingress;
        wire rx_id_t grant_rank = grant_lane - cursor;

        always @(posedge clk) if (history && rst_n) begin
            a_offer_exactly_when_work_exists: assert (offered == (active && (|completed_heads)));
            a_offer_selects_completed_head: assert (!offered || completed_heads[grant_lane]);
            if ($past(rst_n))
                a_offer_advances_cursor_once: assert (cursor == ($past(offered) ?
                    $past(grant_lane) + rx_id_t'(1) : $past(cursor)));
            c_competing_heads: cover (offered && $countones(completed_heads) > 1);
        end

        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            assign completed_heads[p] = dut.rx.g_ingress[p].lane.closed_q != 0;
            wire rx_id_t wait_rank = rx_id_t'(p) - cursor;
            wire selected = offered && grant_lane == rx_id_t'(p);
            always @(posedge clk) if (history && rst_n) begin
                a_no_earlier_head_skipped: assert (!offered || !completed_heads[p] || grant_rank <= wait_rank);
                if (active && $past(rst_n && active && completed_heads[p] && !selected))
                    a_waiting_rank_decreases: assert (wait_rank < $past(wait_rank));
            end
        end
    end

    // Bounded activation of the public three-frame witness. The unrestricted
    // drain-isolation group does not use this stimulus constraint.
    if (CHECK_GROUP == 16) begin : g_rejected_drain_witness
        localparam admission_policy_t WITNESS_POLICY = '{limit: 16, minimum: '0, alpha: '0,
                                                         ecn_threshold: 16, ecn_enable: 0};
        localparam ingress_metadata_t GOOD_HEADER = '{16'd60, 8'd0, 8'd0, 16'd9, 2'b01};
        localparam ingress_metadata_t REJECTED_HEADER = '{16'd60, 8'd255, 8'd0, 16'd9, 2'b01};
        logic [4:0] cycle = 0;
        always @(posedge clk) begin
            if (cycle != '1)
                cycle <= cycle + 5'd1;
            assume (rst_n == (cycle >= 3));
            assume (run_enable == (cycle >= 4));
            assume (!dynamic_policy && (&egress_ready));
            for (int q = 0; q < N_Q; q++)
                assume (policy[q] == WITNESS_POLICY);
            for (int p = 0; p < N_RX; p++) begin
                if (p < 2 && cycle inside {[5:12]}) begin
                    assume (ingress[p].valid && ingress[p].metadata == GOOD_HEADER);
                    assume (ingress[p].beat.last == (cycle == 12));
                    assume (ingress[p].beat.keep == (cycle == 12 ? 8'h0f : 8'hff));
                end else if (p == 1 && cycle inside {[13:15]}) begin
                    assume (ingress[p].valid && ingress[p].metadata == REJECTED_HEADER);
                    assume (ingress[p].beat.last == (cycle == 15) && ingress[p].beat.keep == 8'hff);
                end else begin
                    assume (!ingress[p].valid);
                end
            end
        end
    end

    if (CHECK_GROUP == 194 && PROFILE == SMALL) begin : g_receiving_suffix_service
        wire offered = dut.rx.write_grant.present;
        wire rx_id_t cursor = dut.rx.write_cursor_q;
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_SUFFIX_LANE dut.rx.g_ingress[p].lane
            wire selected = offered && dut.rx.write_grant.ingress == rx_id_t'(p);
            wire priority_here = cursor == rx_id_t'(p);
            wire [2:0] closed = `TM20_SUFFIX_LANE.closed_q;
            wire [2:0] receiving_closed = `TM20_SUFFIX_LANE.receiving_closed_q;
            wire [2:0] word = `TM20_SUFFIX_LANE.word_q;
            wire receiving = `TM20_SUFFIX_LANE.receiving_live;
            wire takes = `TM20_SUFFIX_LANE.write_take;
            wire same_receiver = `TM20_SUFFIX_LANE.same_receive_write;
            wire closes = `TM20_SUFFIX_LANE.assembly_close;
            wire final_beat = `TM20_SUFFIX_LANE.head.beat.last;
            wire nonterminal_close = closes && !final_beat;
            wire [31:0] budget = 2 * (int'(closed) - int'(receiving_closed) + 1) - int'(priority_here);
            always @(posedge clk) if (history && rst_n) begin
                // Old stage geometry (9/10), accepted round-robin service
                // (24 and small physical ownership), and old frame framing (23).
                assume (int'(`TM20_SUFFIX_LANE.stage_used) <= 2);
                assume (receiving_closed <= closed && (receiving || receiving_closed == 0));
                assume (!takes || closed != 0);
                assume (same_receiver == (takes && receiving && receiving_closed != 0 &&
                    receiving_closed == closed));
                assume (!receiving || int'(closed) - int'(takes) >= int'(`TM20_SUFFIX_LANE.aborted_unwritten));
                assume (offered == (active && (dut.rx.g_ingress[0].lane.closed_q != 0 ||
                    dut.rx.g_ingress[1].lane.closed_q != 0)));
                assume (!offered || dut.write_accept);
                assume (takes == selected);
                assume (!active || closed == 0 || !priority_here || selected);
                if ($past(rst_n))
                    assume (cursor == ($past(offered) ? $past(dut.rx.write_grant.ingress) + rx_id_t'(1) :
                        $past(cursor)));
                assume (!nonterminal_close || word == 7);
                // A newly closed nonterminal cell has at most two writes
                // ahead including its own. Priority saves one edge. With
                // an older suffix entry still present the remaining service
                // budget and current assembly word share that finite window.
                a_pending_stage_keeps_the_running_epoch: assert (closed == 0 || active);
                a_receiving_has_at_most_one_closed_cell: assert (receiving_closed <= 1);
                a_pending_receive_cell_drains_before_next_closure: assert (
                    receiving_closed == 0 || int'(word) + int'(budget) <= 4);
                a_receive_suffix_removal_counts_fit_one_cell: assert (
                    `TM20_SUFFIX_LANE.receiving_after_write <= 1 &&
                    `TM20_SUFFIX_LANE.invalidated_closed <= 1 && `TM20_SUFFIX_LANE.aborted_unwritten <= 1);
            end
            `undef TM20_SUFFIX_LANE
        end
    end

    if (CHECK_GROUP == 206 && PROFILE == PRIMARY) begin : g_primary_stage_residues
        logic [N_RX-1:0] completed_heads;
        wire offered = dut.rx.write_grant.present;
        wire rx_id_t cursor = dut.rx.write_cursor_q;
        wire rx_id_t grant_lane = dut.rx.write_grant.ingress;
        wire rx_id_t grant_rank = grant_lane - cursor;
        always @(posedge clk) if (history && rst_n) begin
            // Exact production offer rotation (24) and accepted write from
            // the old free population and reserved-credit proofs (114).
            assume (offered == (active && (|completed_heads)));
            assume (!offered || dut.write_accept);
            if ($past(rst_n))
                assume (cursor == ($past(offered) ? $past(grant_lane) + rx_id_t'(1) : $past(cursor)));
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_PRIMARY_STAGE dut.rx.g_ingress[p].lane
            wire [2:0] closed = `TM20_PRIMARY_STAGE.closed_q;
            wire [2:0] receiving_closed = `TM20_PRIMARY_STAGE.receiving_closed_q;
            wire [2:0] word = `TM20_PRIMARY_STAGE.word_q;
            wire takes = `TM20_PRIMARY_STAGE.write_take;
            wire receiving = `TM20_PRIMARY_STAGE.receiving_live;
            wire nonterminal_close = `TM20_PRIMARY_STAGE.assembly_close && !`TM20_PRIMARY_STAGE.head.beat.last;
            wire rx_id_t distance = rx_id_t'(p) - cursor;
            wire [31:0] drain_budget = N_RX * (int'(closed) - 1) + int'(distance) + 1;
            assign completed_heads[p] = closed != 0;
            always @(posedge clk) if (history && rst_n) begin
                // Conditional service induction bounds all closed entries
                // by two. The actual lane supplies ring/suffix and framing
                // geometry (9/10/23) and exact round-robin selection (24).
                assume (closed <= 2);
                assume (takes == (offered && grant_lane == rx_id_t'(p)));
                assume (!takes || closed != 0);
                assume (!offered || closed == 0 || grant_rank <= distance);
                assume (receiving_closed <= closed && (receiving || receiving_closed == 0));
                assume (`TM20_PRIMARY_STAGE.same_receive_write ==
                    (takes && receiving && receiving_closed != 0 && receiving_closed == closed));
                assume (!receiving || int'(closed) - int'(takes) >= int'(`TM20_PRIMARY_STAGE.aborted_unwritten));
                assume (!nonterminal_close || word == 7);
                a_primary_closed_work_keeps_running: assert (closed == 0 || active);
                // Each waiting edge decreases the cyclic service budget by
                // at least one. A nonterminal closure is eight words apart
                // and arrives after the previous completed entries drain.
                a_primary_word_and_pending_service_fit_eight_edges: assert (
                    closed == 0 || int'(word) + int'(drain_budget) <= 8);
                a_primary_nonterminal_closure_drains_older_entries: assert (!nonterminal_close || closed == 0 ||
                    (closed == 1 && takes));
                a_primary_stage_use_leaves_room: assert (`TM20_PRIMARY_STAGE.stage_used <= 3);
                a_primary_closed_after_write_fits_two: assert (`TM20_PRIMARY_STAGE.closed_after_write <= 2);
                a_primary_receiving_suffix_fits_one: assert (receiving_closed <= 1 &&
                    `TM20_PRIMARY_STAGE.receiving_after_write <= 1 &&
                    `TM20_PRIMARY_STAGE.invalidated_closed <= 1 && `TM20_PRIMARY_STAGE.aborted_unwritten <= 1);
            end
            `undef TM20_PRIMARY_STAGE
        end
    end

    if (CHECK_GROUP == 209 && PROFILE == PRIMARY) begin : g_primary_stage_wrap_witness
        localparam int WORDS = RX_STAGING_CELLS * (CELL_W / DATA_W);
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [1:0] startup = 0;
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy && egress_ready == '0);
            for (int q = 0; q < N_Q; q++)
                assume (policy[q] == STATIC_POLICY);
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            logic [$clog2(WORDS+1)-1:0] supplied;
            ingress_t source;
            always_comb begin
                source = '0;
                if (active && int'(supplied) < WORDS) begin
                    source.valid = 1;
                    source.metadata.length = 16'(WORDS * (DATA_W / 8));
                    source.beat.keep = '1;
                    source.beat.last = supplied == WORDS-1;
                end
            end
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    supplied <= '0;
                else if (source.valid && ingress_ready[p])
                    supplied <= supplied + 1'b1;
            end
            always @(posedge clk) begin
                assume (ingress[p] == source);
                if (history && active)
                    c_accepted_write_wraps_stage_head: cover (dut.rx.g_ingress[p].lane.write_take &&
                        dut.rx.g_ingress[p].lane.stage_head_q == '1);
            end
        end
    end

    if (CHECK_GROUP == 212 && PROFILE == PRIMARY) begin : g_primary_drain_overlap_witness
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        localparam ingress_metadata_t GOOD_HEADER = '{16'd60, 8'd0, 8'd0, 16'd9, 2'b01};
        localparam ingress_metadata_t REJECTED_HEADER = '{16'd60, 8'd255, 8'd0, 16'd9, 2'b01};
        wire rx_id_t competing_lane = ingress_witness + rx_id_t'(1);
        logic [5:0] cycle = 0;
        always @(posedge clk) begin
            if (cycle != '1)
                cycle <= cycle + 1'b1;
            assume (rst_n == (cycle >= 3));
            assume (run_enable == (cycle >= 4));
            assume (!dynamic_policy && (&egress_ready) && ram_data == '0);
            for (int q = 0; q < N_Q; q++)
                assume (policy[q] == STATIC_POLICY);
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_source
            wire watched = ingress_witness == rx_id_t'(p);
            wire competing = competing_lane == rx_id_t'(p);
            ingress_t source;
            always_comb begin
                source = '0;
                // The first write advances the round-robin cursor past the
                // watched lane. The adjacent lane takes the first competing
                // write while the watched lane enters rejected drain.
                if ((watched && cycle inside {[5:12]}) ||
                    ((watched || competing) && cycle inside {[13:20]})) begin
                    source.valid = 1;
                    source.metadata = GOOD_HEADER;
                    source.beat.last = cycle == 12 || cycle == 20;
                    source.beat.keep = source.beat.last ? 8'h0f : 8'hff;
                end else if (watched && cycle inside {[21:23]}) begin
                    source.valid = 1;
                    source.metadata = REJECTED_HEADER;
                    source.beat.last = cycle == 23;
                    source.beat.keep = '1;
                end
            end
            always @(posedge clk) assume (ingress[p] == source);
        end
    end
