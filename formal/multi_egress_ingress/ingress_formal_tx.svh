    if (CHECK_GROUP == 39) begin : g_tx_cover_witness
        // Limit only the reachability search. The configured safety proofs
        // retain arbitrary contract-legal traffic, stalls, resets and policies.
        logic [1:0] startup = 0;
        logic cancel_after_issue = 0;
        localparam tm_scheduler_pkg::bucket_config_t SHAPED =
            '{enabled: 1'b1, rate: 20'(MAX_RATE), capacity: 16'(MAX_FRAME_BYTES)};

        always @(posedge clk) begin
            if (startup < 2)
                startup <= startup + 1'b1;
            if (rst_n && witness[0] && ram_read.enable)
                cancel_after_issue <= 1;
            assume (rst_n == (startup == 2 && !cancel_after_issue));
            assume (run_enable == rst_n && !dynamic_policy && &egress_ready && ram_data == '0);
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            always @(posedge clk) begin
                assume (policy[q] == admission_policy_t'{limit: cell_count_t'(N_CELL), ecn_threshold: 1, default: 0});
                assume (queue_config[q] == tm_scheduler_pkg::queue_schedule_t'{quantum: 13'd192, bucket: SHAPED});
            end
        end
        for (genvar lane = 0; lane < N_RX; lane++) begin : g_lane
            logic [4:0] beat_index;
            ingress_t next_beat;
            always @(posedge clk or negedge rst_n)
                if (!rst_n)
                    beat_index <= '0;
                else if (ingress[lane].valid && ingress_ready[lane])
                    beat_index <= beat_index + 1'b1;
            always_comb begin
                next_beat = '0;
                if (active && beat_index < 24) begin
                    next_beat.valid = 1;
                    next_beat.beat = '{64'b0, 8'hff, beat_index == 23};
                    next_beat.metadata = '{16'd192, 8'(lane), 8'b0, 16'(lane), 2'b0};
                end
            end
            always @(posedge clk) begin
                assume (ingress[lane] == next_beat);
                assume (port_config[lane] == tm_scheduler_pkg::port_schedule_t'{
                    mode: witness[1] ? PURE_DRR : STRICT_DRR, strict_class: 0, bucket: SHAPED});
            end
        end
    end

    if (CHECK_GROUP inside {26, 37, 39}) begin : g_tx_read_service
        import tm_memory_tx_pkg::*;
        wire tx_issue_t issued = dut.pooled.system.issue;
        wire [N_TX-1:0] eligible = dut.pooled.system.controller.eligible;
        tx_id_t cursor, winner;
        logic served;

        always_comb begin
            winner = '0;
            served = 0;
            for (int distance = 0; distance < N_TX; distance++) begin
                tx_id_t lane;
                lane = tx_id_t'((int'(cursor) + distance) % N_TX);
                if (eligible[lane] && !served) begin
                    winner = lane;
                    served = 1;
                end
            end
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                cursor <= '0;
            else if (served)
                cursor <= tx_id_t'((int'(winner) + 1) % N_TX);
        end
        always @(posedge clk) if (history && rst_n) begin
            a_read_cursor_history: assert (dut.pooled.system.controller.arbiter.cursor == cursor);
            a_issue_first_eligible: assert (issued.enable == served && (!served || issued.egress == winner));
            a_issue_only_in_run: assert (!issued.enable || active);
            c_read_arbiter_contention: cover (served && $countones(eligible) > 1);
        end

        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            logic [$clog2(N_TX+1)-1:0] waited;
            wire delivered = issued.enable && issued.egress == tx_id_t'(p);
            wire [31:0] distance = (p + N_TX - int'(cursor)) % N_TX;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    waited <= '0;
                else if (!eligible[p] || delivered)
                    waited <= '0;
                else
                    waited <= waited + 1'b1;
            end
            always @(posedge clk) if (history && rst_n) begin
                a_read_service_rank: assert (int'(waited) + int'(distance) < N_TX);
                a_read_service_bound: assert (!eligible[p] || int'(waited) < N_TX - 1 || delivered);
                c_continuous_request_waits_then_issues: cover (eligible[p] && delivered && waited != 0);
            end
        end
    end

    if (CHECK_GROUP == 44) begin : g_queue_singleton
        wire queue_publication_t publication = dut.pooled.system.scheduler.queues.published;
        logic [N_Q-1:0] singleton_exchange;
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            wire queue_dispatch_t old_pop = dut.pooled.system.scheduler.queues.dispatched[q / N_CLASS];
            wire insert = publication.present && publication.qid == qid_t'(q);
            wire remove = old_pop.present && old_pop.qid == qid_t'(q);
            desc_count_t count;
            desc_id_t last_inserted;
            assign singleton_exchange[q] = insert && remove && count == desc_count_t'(1);

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    count <= '0;
                    last_inserted <= '0;
                end else begin
                    count <= count + desc_count_t'(insert) - desc_count_t'(remove);
                    if (insert)
                        last_inserted <= publication.desc;
                end
            end
            always @(posedge clk) if (history && rst_n)
                a_pop_old_singleton: assert (!singleton_exchange[q] || old_pop.desc == last_inserted);
        end
        always @(posedge clk) if (history && rst_n)
            c_old_singleton_exchange: cover (|singleton_exchange);
    end

    if (CHECK_GROUP == 45) begin : g_held_final_witness
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [1:0] startup = 0;
        logic [3:0] sent;
        logic held_last;
        wire first_final_offer = egress[0].valid && egress[0].beat.last && !held_last;
        ingress_t source;

        always_comb begin
            source = '0;
            if (active && sent < 8) begin
                source.valid = 1;
                source.metadata.length = 16'd60;
                source.beat.last = sent == 7;
                source.beat.keep = sent == 7 ? 8'h0f : 8'hff;
            end
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy && ram_data == '0);
            assume (ingress[0] == source);
            assume (egress_ready == N_TX'(!first_final_offer));
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                sent <= '0;
                held_last <= 0;
            end else begin
                if (ingress[0].valid && ingress_ready[0])
                    sent <= sent + 1'b1;
                if (first_final_offer)
                    held_last <= 1;
            end
        end
        for (genvar p = 1; p < N_RX; p++) begin : g_idle_source
            always @(posedge clk) assume (ingress[p] == '0);
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_static_queue
            always @(posedge clk) assume (policy[q] == STATIC_POLICY);
        end
    end

    // These boundary properties leave ownership of the buffered chain and
    // its oldest slot to the separate composed transport proof.
    if (CHECK_GROUP inside {42, 43, 45}) begin : g_tx_output_boundary
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            wire accepted = egress[p].valid && egress_ready[p];
            if (CHECK_GROUP inside {42, 45}) begin : g_return
                always @(posedge clk) if (history && rst_n) begin
                    a_physical_return_requires_accept: assert (
                        !(dut.pooled.tx_present[p] || dut.pooled.tx_final[p]) || accepted);
                    if (CHECK_GROUP != 45 || p == 0) begin
                        c_stalled_last_beat: cover (egress[p].valid && !egress_ready[p] && egress[p].beat.last);
                        c_accepted_last_beat: cover (accepted && egress[p].beat.last);
                    end
                end
            end else begin : g_presentation
                wire head_available = active && dut.pooled.system.active_owner[p].present &&
                    dut.pooled.system.controller.g_tx[p].slots.head_buffered;
                always @(posedge clk) if (history && rst_n) begin
                    a_tx_offer_when_head_available: assert (egress[p].valid == head_available);
                    c_present_buffered_head_while_stalled: cover (head_available && !egress_ready[p]);
                end
            end
        end
    end

    if (CHECK_GROUP == 49) begin : g_tx_frame_ownership
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            queue_binding_t expected_active, expected_successor;
            wire queue_binding_t binding = dut.pooled.system.binding[p];
            wire queue_binding_t actual_active = dut.pooled.system.active_owner[p];
            wire queue_binding_t actual_successor = dut.pooled.system.next_owner[p];
            wire accepted = egress[p].valid && egress_ready[p];
            wire terminal = accepted && egress[p].beat.last;

            // Track logical roles instead of mirroring the scheduler's two
            // physical indices. Only an accepted terminal beat removes the old
            // active owner. A dispatch then becomes active or the successor.
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    expected_active <= '0;
                    expected_successor <= '0;
                end else if (terminal) begin
                    expected_active <= expected_successor.present ? expected_successor : binding;
                    expected_successor <= '0;
                end else if (binding.present) begin
                    if (expected_active.present)
                        expected_successor <= binding;
                    else
                        expected_active <= binding;
                end
            end

            always @(posedge clk) if (history && rst_n) begin
                a_active_owner_matches_ordered_dispatch: assert (actual_active.present == expected_active.present &&
                    (!expected_active.present || actual_active == expected_active));
                a_successor_follows_active_owner: assert (actual_successor.present == expected_successor.present &&
                    (!expected_successor.present || actual_successor == expected_successor));
                a_successor_requires_an_active_owner: assert (!expected_successor.present || expected_active.present);
                a_dispatch_respects_empty_successor: assert (!binding.present || !expected_successor.present);
                a_terminal_requires_old_owner: assert (!terminal || expected_active.present);
                a_terminal_releases_one_physical_descriptor: assert (dut.pooled.pools.desc_present[p] == terminal);
                c_terminal_promotes_successor: cover (terminal && expected_successor.present);
                c_terminal_binds_replacement: cover (terminal && binding.present);
            end
        end
    end

    if (CHECK_GROUP inside {5, 25, 36, 39, 40, 51}) begin : g_composed_tx
        import tm_memory_tx_pkg::*;
        typedef struct packed {
            bit valid;
            tx_id_t port;
            data_slot_t slot;
        } due_t;
        due_t [MEM_RD_LATENCY-1:0] routes;
        wire tx_issue_t issue = dut.pooled.system.issue;
        wire tx_capture_t captured = dut.pooled.system.capture;
        wire due_t due = routes[MEM_RD_LATENCY-1];

        always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                routes <= '0;
            else begin
                routes[0] <= '{issue.enable, issue.egress, issue.slot};
                for (int stage = 1; stage < MEM_RD_LATENCY; stage++)
                    routes[stage] <= routes[stage-1];
            end
        end
        always @(posedge clk) if (history)
            c_tx_reset_outstanding: cover (!rst_n && $past(rst_n && issue.enable));
        always @(posedge clk) if (history && rst_n) begin
            a_tx_due_exact: assert (captured.enable == due.valid &&
                                   (!due.valid || {captured.egress, captured.slot} == {due.port, due.slot}));
            a_tx_read_exact: assert (ram_read.enable == issue.enable &&
                (!issue.enable || ram_read.address == issue.cell_ref.address));
            if (CHECK_GROUP == 5) begin
                a_tx_issue_old_owned: assert (!issue.enable ||
                    !dut.pooled.pools.cells.free_bits[issue.cell_ref.address]);
                a_tx_memory_distinct: assert (!ram_read.enable || !ram_write.enable ||
                                               ram_read.address != ram_write.address);
            end else begin
                a_due_payload_is_sampled_bus: assert (!due.valid || captured.data == ram_data);
                c_actual_response_capture: cover (due.valid && captured.enable);
            end
        end

        if (CHECK_GROUP inside {25, 36, 39}) begin : g_due_destination
            for (genvar p = 0; p < N_TX; p++) begin : g_lane
                for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_slot
                    always @(posedge clk) if (history && rst_n)
                        a_due_writes_only_expected_slot: assert (
                            dut.pooled.system.controller.g_tx[p].slots.g_slot[s].capture_here ==
                            (due.valid && due.port == tx_id_t'(p) && due.slot == data_slot_t'(s)));
                end
            end
        end

        if (CHECK_GROUP inside {36, 39}) begin : g_check_configured_traffic
            always @(posedge clk) if (history && rst_n && issue.enable) begin
                c_issue_with_pure_drr: cover (port_config[issue.egress].mode == PURE_DRR);
                c_issue_with_strict_shaping: cover (port_config[issue.egress].mode == STRICT_DRR &&
                                                    port_config[issue.egress].bucket.enabled);
            end
        end

        if (CHECK_GROUP inside {5, 51}) for (genvar p = 0; p < N_TX; p++) begin : g_lane
            `define TM20_FORMAL_SLOTS dut.pooled.system.controller.g_tx[p].slots
            slot_state_t [DATA_SLOTS-1:0] expected_state;
            tx_cell_t [DATA_SLOTS-1:0] expected_owner;
            data_slot_t [DATA_SLOTS-1:0] in_order;
            data_slot_t read_head, write_tail;
            localparam int COUNT_WIDTH = $clog2(DATA_SLOTS + 1);
            logic [COUNT_WIDTH-1:0] count;
            logic accepted, final_frame, final_cell, reserve, eligible;
            localparam int BEATS_PER_CELL = CELL_W / DATA_W;
            logic [$clog2(BEATS_PER_CELL)-1:0] accepted_position;
            queue_binding_t owner;
            int remaining, packet_beats;

            assign owner = dut.pooled.system.active_owner[p];
            assign remaining = int'(dut.pooled.system.remaining[p]);
            assign packet_beats = (int'(owner.metadata.length) + 7) / 8;
            assign eligible = active && owner.present && count != 0 &&
                expected_state[in_order[read_head]] == BUFFERED;
            assign accepted = egress[p].valid && egress_ready[p];
            if (CHECK_GROUP == 5) begin : g_frame_length
                assign final_frame = accepted && remaining == 1;
                assign final_cell = accepted && (final_frame ||
                    (packet_beats - remaining) % BEATS_PER_CELL == BEATS_PER_CELL - 1);
            end else begin : g_accepted_cell
                assign final_frame = accepted && egress[p].beat.last;
                assign final_cell = accepted && (final_frame || &accepted_position);
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)
                        accepted_position <= '0;
                    else if (accepted)
                        accepted_position <= final_frame ? '0 : accepted_position + 1'b1;
                end
                always @(posedge clk) if (history && rst_n)
                    a_cell_position_follows_accepted_beats: assert (
                        dut.pooled.system.controller.g_tx[p].serializer.beat_index == accepted_position);
            end
            assign reserve = issue.enable && issue.egress == tx_id_t'(p);

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    read_head <= '0;
                    write_tail <= '0;
                    count <= '0;
                end else begin
                    if (reserve)
                        write_tail <= write_tail == data_slot_t'(DATA_SLOTS-1) ? '0 : write_tail + data_slot_t'(1);
                    if (final_cell)
                        read_head <= read_head == data_slot_t'(DATA_SLOTS-1) ? '0 : read_head + data_slot_t'(1);
                    count <= count + COUNT_WIDTH'(reserve) - COUNT_WIDTH'(final_cell);
                end
            end
            always @(posedge clk) if (rst_n && reserve)
                in_order[write_tail] <= issue.slot;

            always @(posedge clk) if (history && rst_n) begin
                a_tx_capacity: assert (int'(count) <= DATA_SLOTS && int'(read_head) < DATA_SLOTS &&
                                       int'(write_tail) < DATA_SLOTS);
                a_tx_first_eligible: assert (egress[p].valid == eligible);
                a_tx_accepted_feedback: assert (dut.pooled.system.accept[p] == {accepted, final_frame});
                a_tx_return_after_accept: assert (dut.pooled.tx_present[p] == final_cell &&
                                                dut.pooled.tx_final[p] == final_frame);
                a_tx_no_retire_bypass: assert (!reserve || (int'(count) < DATA_SLOTS &&
                    int'(issue.slot) < DATA_SLOTS && expected_state[issue.slot] == FREE));
                if (CHECK_GROUP == 5) begin
                    a_tx_return_owner: assert (!final_cell ||
                        (dut.pooled.tx_cell[p] == expected_owner[in_order[read_head]].address &&
                         dut.pooled.tx_desc[p] == owner.desc && dut.pooled.tx_qid[p] == owner.qid &&
                         expected_owner[in_order[read_head]].desc == owner.desc));
                    a_tx_hold: assert (!$past(rst_n && egress[p].valid && !egress_ready[p]) ||
                                       egress[p] == $past(egress[p]));
                end else begin
                    a_slots_are_a_circular_fifo: assert (int'(write_tail) == (int'(read_head) + int'(count)) % DATA_SLOTS);
                    a_physical_ring_pointers_match: assert (`TM20_FORMAL_SLOTS.insert == (DATA_SLOTS'(1) << write_tail) &&
                        `TM20_FORMAL_SLOTS.consume == (DATA_SLOTS'(1) << read_head));
                    a_return_uses_oldest_issued_cell: assert (!final_cell ||
                        (dut.pooled.tx_cell[p] == expected_owner[read_head].address &&
                         dut.pooled.tx_desc[p] == expected_owner[read_head].desc));
                end
                c_tx_full_due_retire: cover (int'(count) == DATA_SLOTS && final_cell &&
                                             due.valid && due.port == tx_id_t'(p));
                c_tx_held_final: cover (egress[p].valid && !egress_ready[p] && egress[p].beat.last);
            end

            for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_slot
                wire reserve_slot = reserve && issue.slot == data_slot_t'(s);
                wire fill_slot = due.valid && due.port == tx_id_t'(p) && due.slot == data_slot_t'(s);
                wire retire_slot = final_cell && in_order[read_head] == data_slot_t'(s);
                cell_payload_t due_data;
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)
                        expected_state[s] <= FREE;
                    else if (reserve_slot)
                        expected_state[s] <= OUTSTANDING;
                    else if (fill_slot)
                        expected_state[s] <= BUFFERED;
                    else if (retire_slot)
                        expected_state[s] <= FREE;
                end
                always @(posedge clk) begin
                    if (reserve_slot)
                        expected_owner[s] <= issue.cell_ref;
                    if (fill_slot)
                        due_data <= ram_data;
                end
                always @(posedge clk) if (history && rst_n) begin
                    a_tx_physical_enables: assert (`TM20_FORMAL_SLOTS.g_slot[s].reserve_here == reserve_slot &&
                        `TM20_FORMAL_SLOTS.g_slot[s].capture_here == fill_slot &&
                        `TM20_FORMAL_SLOTS.g_slot[s].retire_here == retire_slot);
                    a_tx_slot_state: assert (`TM20_FORMAL_SLOTS.state[s] == expected_state[s]);
                    a_tx_slot_owner: assert (expected_state[s] == FREE ||
                                              `TM20_FORMAL_SLOTS.cell_ref[s] == expected_owner[s]);
                    if (CHECK_GROUP == 5)
                        a_tx_capture_payload: assert (expected_state[s] != BUFFERED ||
                                                       `TM20_FORMAL_SLOTS.payload[s] == due_data);
                end
                if (CHECK_GROUP == 51) begin : g_occupancy
                    int distance, in_flight;
                    always_comb begin
                        distance = (s + DATA_SLOTS - int'(read_head)) % DATA_SLOTS;
                        in_flight = 0;
                        for (int stage = 0; stage < MEM_RD_LATENCY; stage++)
                            in_flight += int'(routes[stage].valid && routes[stage].port == tx_id_t'(p) &&
                                              routes[stage].slot == data_slot_t'(s));
                    end
                    always @(posedge clk) if (history && rst_n) begin
                        a_nonfree_slots_form_the_live_interval: assert ((expected_state[s] != FREE) ==
                            (distance < int'(count)));
                        a_issued_position_remains_stable: assert (expected_state[s] == FREE || in_order[s] == data_slot_t'(s));
                        a_outstanding_slot_has_one_due_response: assert (in_flight == int'(expected_state[s] == OUTSTANDING));
                    end
                end
            end
            `undef TM20_FORMAL_SLOTS
        end
    end
