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

    if (CHECK_GROUP inside {158, 159, 160}) begin : g_queue_generation
        `define TM20_PHYSICAL_QUEUE dut.pooled.system.scheduler.queues
        wire qid_t queue_id = qid_t'(link_witness);
        wire tx_id_t egress_id = tx_id_t'(int'(queue_id) / N_CLASS);
        wire queue_head_t old_head = `TM20_PHYSICAL_QUEUE.head[queue_id];
        wire queue_dispatch_t dispatch = `TM20_PHYSICAL_QUEUE.dispatched[egress_id];
        wire queue_binding_t binding = `TM20_PHYSICAL_QUEUE.binding[egress_id];
        wire removed = dispatch.present && dispatch.qid == queue_id;
        wire published_here = publication.present && publication.qid == queue_id;
        wire singleton = `TM20_PHYSICAL_QUEUE.depth[queue_id] == desc_count_t'(1);
        wire replaces_head = published_here && (!old_head.present || (removed && singleton));
        wire follows_link = removed && !singleton;
        wire watched_publication = publication.present && publication.desc == witness;
        wire refills_witness = follows_link && `TM20_PHYSICAL_QUEUE.successor[egress_id] == witness;
        queue_metadata_t last_accepted_metadata, expected_head_metadata;
        logic recorded, observed_head;

        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                recorded <= 0;
                observed_head <= 0;
            end else begin
                if (watched_publication)
                    recorded <= 1;
                if (replaces_head)
                    observed_head <= watched_publication;
                else if (removed)
                    observed_head <= refills_witness && recorded;
            end
        end
        always @(posedge clk) begin
            if (rst_n && watched_publication)
                last_accepted_metadata <= publication.metadata;
            if (replaces_head && watched_publication)
                expected_head_metadata <= publication.metadata;
            else if (refills_witness && recorded)
                expected_head_metadata <= last_accepted_metadata;
        end

        always @(posedge clk) if (history && rst_n) begin
            a_publication_writes_its_descriptor_record: assert (!recorded ||
                `TM20_PHYSICAL_QUEUE.head_cache.metadata[witness] == last_accepted_metadata);
            a_observed_queue_head_preserves_publication: assert (!observed_head ||
                (old_head.present && old_head.desc == witness && old_head.metadata == expected_head_metadata));
            if (CHECK_GROUP == 158)
                a_dispatch_copies_the_old_queue_view: assert (!removed ||
                    (binding.present && binding.qid == queue_id && binding.desc == old_head.desc &&
                     dispatch.desc == old_head.desc && binding.metadata == old_head.metadata));
            if (CHECK_GROUP == 160)
                c_neighbor_dispatches_observed_queue_generation: cover (observed_head && removed &&
                    binding.metadata.length == 72 && binding.desc == witness);
        end
        `undef TM20_PHYSICAL_QUEUE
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

    if (CHECK_GROUP inside {45, 215, 216, 217}) begin : g_held_final_witness
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [1:0] startup = 0;
        logic [3:0] sent;
        logic held_last;
        wire tx_id_t destination = CHECK_GROUP == 217 ? egress_witness : '0;
        wire first_final_offer = egress[destination].valid && egress[destination].beat.last && !held_last;
        ingress_t source;

        always_comb begin
            source = '0;
            if (active && sent < 8) begin
                source.valid = 1;
                source.metadata.length = CHECK_GROUP inside {45, 217} ? 16'd60 : 16'd64;
                source.metadata.destination = 8'(destination);
                source.beat.last = sent == 7;
                source.beat.keep = CHECK_GROUP inside {45, 217} && sent == 7 ? 8'h0f : 8'hff;
                source.beat.data = CHECK_GROUP == 216 ? '1 : '0;
            end
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy && ram_data == (CHECK_GROUP == 216 ? '1 : '0));
            assume (ingress[0] == source);
            if (CHECK_GROUP == 217)
                assume (egress_ready == ~(N_TX'(first_final_offer) << destination));
            else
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

    if (CHECK_GROUP inside {214, 215, 216}) begin : g_tx_payload_preservation
        import tm_memory_tx_pkg::*;
        wire tx_issue_t issue = dut.pooled.system.issue;
        wire tx_capture_t due = dut.pooled.system.capture;
        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            `define TM20_PAYLOAD_TX dut.pooled.system.controller.g_tx[p]
            wire stalls = egress[p].valid && !egress_ready[p];
            always @(posedge clk) if (CHECK_GROUP == 214 && rst_n) begin
                if (!history) begin
                    // The ordered ring binds both old one-hot positions
                    // independently of the stored data (68).
                    assume ($onehot(`TM20_PAYLOAD_TX.slots.consume) && $onehot(`TM20_PAYLOAD_TX.slots.insert));
                    // A valid offer precludes idle. The caller may take
                    // RUN low only on an idle edge (legal_caller).
                    assume (!stalls || run_enable);
                end else if ($past(rst_n && stalls)) begin
                    a_stalled_offer_keeps_the_complete_old_beat: assert (egress[p] == $past(egress[p]));
                end
            end
            for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_slot
                wire captures = due.enable && due.egress == tx_id_t'(p) && due.slot == data_slot_t'(s);
                wire reserves = issue.enable && issue.egress == tx_id_t'(p) && issue.slot == data_slot_t'(s);
                wire cell_payload_t payload = `TM20_PAYLOAD_TX.slots.payload[s];
                wire [$clog2(CELL_W/DATA_W)-1:0] position = `TM20_PAYLOAD_TX.serializer.beat_index;
                always @(posedge clk) if (rst_n) begin
                    if (CHECK_GROUP == 214 && !history) begin
                        // Due responses and new reservations belong to
                        // disjoint old slot states (25/68).
                        assume (!captures || `TM20_PAYLOAD_TX.slots.state[s] == OUTSTANDING);
                        assume (!reserves || `TM20_PAYLOAD_TX.slots.state[s] == FREE);
                        if (egress[p].valid && `TM20_PAYLOAD_TX.slots.consume[s])
                            a_offer_serializes_the_oldest_buffered_payload: assert (
                                egress[p].beat.data == DATA_W'(payload >> (DATA_W * int'(position))));
                    end
                    if (history && $past(rst_n)) begin
                        if ($past(captures)) begin
                            a_captured_payload_matches_due_sample: assert (payload == $past(ram_data));
                            if (CHECK_GROUP == 216 && p == 0 && s == 0)
                                c_neighbor_preserves_a_nonzero_due_sample: cover (payload == $past(ram_data) && (&payload));
                        end else if (CHECK_GROUP == 214) begin
                            a_payload_holds_without_its_own_due_response: assert ($stable(payload));
                        end
                    end
                end
            end
            `undef TM20_PAYLOAD_TX
        end
    end

    // These boundary properties leave ownership of the buffered chain and
    // its oldest slot to the separate composed transport proof.
    if (CHECK_GROUP inside {42, 43, 45, 217}) begin : g_tx_output_boundary
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            wire accepted = egress[p].valid && egress_ready[p];
            if (CHECK_GROUP inside {42, 45, 217}) begin : g_return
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

    if (CHECK_GROUP inside {88, 89, 90}) begin : g_tx_binding_window
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            wire queue_binding_t binding = dut.pooled.system.binding[p];
            wire queue_binding_t old_active = dut.pooled.system.active_owner[p];
            wire queue_binding_t old_successor = dut.pooled.system.next_owner[p];
            wire [31:0] remaining_beats = 32'(dut.pooled.system.remaining[p]);
            wire eligible = running && !old_successor.present &&
                (!old_active.present || remaining_beats <= 16);
            always @(posedge clk) if (history && rst_n) begin
                a_binding_uses_legal_window: assert (!binding.present || eligible);
                if (CHECK_GROUP == 88) begin
                    a_slot_window_uses_old_remaining: assert (dut.pooled.system.scheduler.bind_window[p] == eligible);
                    if ($past(rst_n && !running))
                        a_stopped_frame_slots_hold: assert ($stable({old_active, old_successor, remaining_beats}));
                end else if (p == 0)
                    c_successor_binds_at_threshold: cover (old_active.present && remaining_beats == 16 && binding.present);
            end
        end

        if (CHECK_GROUP != 88) begin : g_focused_window
            localparam int OLD_LENGTH = CHECK_GROUP == 89 ? 136 : 128;
            localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
                ecn_threshold: cell_count_t'(1), default: '0};
            logic [1:0] startup = 0;
            logic [4:0] first_sent, successor_sent;
            ingress_t first, successor;
            always_comb begin
                first = '0;
                successor = '0;
                if (active && int'(first_sent) < OLD_LENGTH / 8) begin
                    first.valid = 1;
                    first.metadata.length = 16'(OLD_LENGTH);
                    first.beat.keep = '1;
                    first.beat.last = int'(first_sent) == OLD_LENGTH / 8 - 1;
                end
                if (active && int'(first_sent) == OLD_LENGTH / 8 && successor_sent < 8) begin
                    successor.valid = 1;
                    successor.metadata.length = 16'd64;
                    successor.metadata.tag_value = 16'd1;
                    successor.beat.keep = '1;
                    successor.beat.last = successor_sent == 7;
                end
            end
            always @(posedge clk) begin
                if (startup < 2) startup <= startup + 1'b1;
                assume (rst_n == (startup == 2));
                assume (run_enable == rst_n && !dynamic_policy && egress_ready == '0);
                assume (ingress[0] == first && ingress[1] == successor);
            end
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    first_sent <= '0;
                    successor_sent <= '0;
                end else begin
                    if (first.valid && ingress_ready[0]) first_sent <= first_sent + 1'b1;
                    if (successor.valid && ingress_ready[1]) successor_sent <= successor_sent + 1'b1;
                end
            end
            for (genvar p = 2; p < N_RX; p++) begin : g_idle_ingress
                always @(posedge clk) assume (ingress[p] == '0);
            end
            for (genvar q = 0; q < N_Q; q++) begin : g_static_queue
                always @(posedge clk) assume (policy[q] == STATIC_POLICY);
            end
        end
    end

    if (CHECK_GROUP inside {92, 93, 94}) begin : g_tx_field_projection
        import tm_memory_tx_pkg::*;
        queue_binding_t [N_TX-1:0] binding, old_active, old_successor;
        egress_t [N_TX-1:0] alternate_egress;
        tm_scheduler_pkg::tx_accept_t [N_TX-1:0] alternate_accept;
        tx_issue_t alternate_issue;
        tx_capture_t alternate_capture;
        cell_lookup_t alternate_lookup;
        logic [N_TX-1:0] alternate_return, alternate_final;
        cell_id_t [N_TX-1:0] alternate_cell;
        qid_t [N_TX-1:0] alternate_qid;
        desc_id_t [N_TX-1:0] alternate_desc;

        function automatic queue_binding_t replace_fields(queue_binding_t original, logic [20:0] fields);
            queue_binding_t result;
            result = original;
            result.metadata.source = rx_id_t'(fields[20:19]);
            result.metadata.tag_value = fields[18:3];
            result.metadata.original_ecn = fields[2:1];
            result.metadata.mark_request = fields[0];
            return result;
        endfunction

        tm_memory_tx #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) alternate (
            .clk, .rst_n, .initialized, .running, .binding, .active_owner(old_active), .next_owner(old_successor),
            .active_index(dut.pooled.system.active_index), .binding_write(dut.pooled.system.binding_write),
            .remaining(dut.pooled.system.remaining), .egress_ready, .egress(alternate_egress), .accept(alternate_accept),
            .committed_write(dut.committed_write), .committed_append(dut.committed_append),
            .cleanup_lookup(dut.cleanup_lookup), .ram_read(), .ram_write(), .ram_data(alternate_ram_data),
            .link_append(), .tx_lookup(alternate_lookup), .abort_lookup(), .tx_next(dut.pooled.system.tx_next),
            .issue(alternate_issue), .capture(alternate_capture), .tx_present(alternate_return),
            .tx_final(alternate_final), .tx_cell(alternate_cell), .tx_qid(alternate_qid), .tx_desc(alternate_desc)
        );

        if (CHECK_GROUP == 92) begin : g_control
            always @(posedge clk) if (history && rst_n) begin
                a_read_route_ignores_payload_and_tags: assert (alternate_issue == dut.pooled.system.issue &&
                    alternate_lookup == dut.pooled.system.tx_lookup &&
                    {alternate_capture.enable, alternate_capture.egress, alternate_capture.slot} ==
                    {dut.pooled.system.capture.enable, dut.pooled.system.capture.egress, dut.pooled.system.capture.slot});
                a_arbiter_state_ignores_payload_and_tags: assert (
                    alternate.arbiter.cursor == dut.pooled.system.controller.arbiter.cursor &&
                    alternate.routes.route == dut.pooled.system.controller.routes.route);
            end
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            `define TM20_ORIGINAL_TX dut.pooled.system.controller.g_tx[p]
            `define TM20_ALTERNATE_TX alternate.g_tx[p]
            assign binding[p] = replace_fields(dut.pooled.system.binding[p], alternate_frame_fields[p][0]);
            assign old_active[p] = replace_fields(dut.pooled.system.active_owner[p], alternate_frame_fields[p][1]);
            assign old_successor[p] = replace_fields(dut.pooled.system.next_owner[p], alternate_frame_fields[p][2]);
            always @(posedge clk) if (history && rst_n) begin
                a_presentation_ignores_payload_and_tags: assert (alternate_egress[p].valid == egress[p].valid);
                if (CHECK_GROUP == 92) begin
                    a_receive_and_return_controls_equal: assert (alternate_accept[p] == dut.pooled.system.accept[p] &&
                        alternate_return[p] == dut.pooled.tx_present[p] && alternate_final[p] == dut.pooled.tx_final[p] &&
                        (!alternate_return[p] || {alternate_cell[p], alternate_qid[p], alternate_desc[p]} ==
                            {dut.pooled.tx_cell[p], dut.pooled.tx_qid[p], dut.pooled.tx_desc[p]}));
                    a_serialization_ignores_opaque_fields: assert (alternate_egress[p].beat.keep == egress[p].beat.keep &&
                        alternate_egress[p].beat.last == egress[p].beat.last);
                    a_traversal_and_slot_controls_equal: assert (
                        `TM20_ALTERNATE_TX.reader.traversal == `TM20_ORIGINAL_TX.reader.traversal &&
                        `TM20_ALTERNATE_TX.slots.state == `TM20_ORIGINAL_TX.slots.state &&
                        `TM20_ALTERNATE_TX.slots.insert == `TM20_ORIGINAL_TX.slots.insert &&
                        `TM20_ALTERNATE_TX.slots.consume == `TM20_ORIGINAL_TX.slots.consume &&
                        `TM20_ALTERNATE_TX.serializer.beat_index == `TM20_ORIGINAL_TX.serializer.beat_index);
                    a_ring_positions_are_one_hot: assert ($onehot(`TM20_ORIGINAL_TX.slots.insert) &&
                        $onehot(`TM20_ORIGINAL_TX.slots.consume));
                end else if (p == 0)
                    c_payload_differs_on_live_offer: cover (egress[p].valid && alternate_egress[p].valid &&
                        alternate_egress[p].beat.data != egress[p].beat.data &&
                        alternate_egress[p].tag_value != egress[p].tag_value);
            end
            if (CHECK_GROUP == 92) begin : g_slot_payload_identity
                for (genvar slot = 0; slot < DATA_SLOTS; slot++) begin : g_slot
                    always @(posedge clk) if (history && rst_n && `TM20_ORIGINAL_TX.slots.state[slot] != FREE)
                        a_occupied_cell_identity_equal: assert (
                            `TM20_ALTERNATE_TX.slots.cell_ref[slot] == `TM20_ORIGINAL_TX.slots.cell_ref[slot]);
                end
            end
            `undef TM20_ALTERNATE_TX
            `undef TM20_ORIGINAL_TX
        end

        if (CHECK_GROUP != 92) begin : g_focused_fields
            localparam int LENGTH = CHECK_GROUP == 93 ? 60 : 64;
            localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
                ecn_threshold: cell_count_t'(1), default: '0};
            logic [1:0] startup = 0;
            logic [3:0] sent;
            ingress_t source;
            always_comb begin
                source = '0;
                if (active && sent < 8) begin
                    source.valid = 1;
                    source.metadata.length = 16'(LENGTH);
                    source.beat.last = sent == 7;
                    source.beat.keep = source.beat.last && LENGTH == 60 ? 8'h0f : 8'hff;
                end
            end
            always @(posedge clk) begin
                if (startup < 2) startup <= startup + 1'b1;
                assume (rst_n == (startup == 2));
                assume (run_enable == rst_n && !dynamic_policy && (&egress_ready));
                assume (ram_data == '0 && alternate_ram_data == '1);
                assume (ingress[0] == source);
            end
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) sent <= '0;
                else if (source.valid && ingress_ready[0]) sent <= sent + 1'b1;
            end
            for (genvar p = 1; p < N_RX; p++) begin : g_idle_ingress
                always @(posedge clk) assume (ingress[p] == '0);
            end
            for (genvar q = 0; q < N_Q; q++) begin : g_static_queue
                always @(posedge clk) assume (policy[q] == STATIC_POLICY);
            end
        end
    end

    if (CHECK_GROUP inside {125, 129, 130}) begin : g_tx_held_credit
        localparam int BEATS_PER_CELL = CELL_W / DATA_W;
        wire qid_t queue_id = qid_t'(witness);
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            wire queue_binding_t active_frame = dut.pooled.system.active_owner[p];
            wire queue_binding_t successor_frame = dut.pooled.system.next_owner[p];
            wire queue_binding_t binding = dut.pooled.system.binding[p];
            wire accepted = egress[p].valid && egress_ready[p];
            wire tm_scheduler_pkg::slot_index_t old_bank = dut.pooled.system.active_index[p];
            int successor_beats, packet_beats, beats_left, accepted_beats, active_credit, total, next_total;
            assign successor_beats = int'(dut.pooled.system.scheduler.scheduler.g_egress[p].frames.beats[~old_bank]);
            logic retires_cell, retires_frame;
            always_comb begin
                packet_beats = (int'(active_frame.metadata.length) + 7) / 8;
                beats_left = int'(dut.pooled.system.remaining[p]);
                accepted_beats = packet_beats - beats_left;
                retires_frame = accepted && beats_left == 1;
                retires_cell = accepted && (retires_frame || accepted_beats % BEATS_PER_CELL == BEATS_PER_CELL - 1);
                active_credit = active_frame.present ? int'(active_frame.metadata.cells) - accepted_beats / BEATS_PER_CELL : 0;
                total = (active_frame.qid == queue_id ? active_credit : 0) +
                    (successor_frame.present && successor_frame.qid == queue_id ? int'(successor_frame.metadata.cells) : 0);
                next_total = total + (binding.present && binding.qid == queue_id ? int'(binding.metadata.cells) : 0) -
                    int'(dut.pooled.tx_present[p] && dut.pooled.tx_qid[p] == queue_id);
            end
            always @(posedge clk) if (history && rst_n) begin
                // The ordered-slot proof (68) supplies the shape, progress
                // and credit events once binding carries the published shape.
                assume (!active_frame.present ||
                    (legal_published_shape(int'(active_frame.metadata.length), active_frame.metadata.cells) &&
                     beats_left inside {[1:packet_beats]}));
                assume (!successor_frame.present || (active_frame.present &&
                    legal_published_shape(int'(successor_frame.metadata.length), successor_frame.metadata.cells) &&
                    successor_beats == (int'(successor_frame.metadata.length) + 7) / 8));
                assume (!binding.present || (!successor_frame.present &&
                    legal_published_shape(int'(binding.metadata.length), binding.metadata.cells)));
                assume (dut.pooled.system.accept[p] == {accepted, retires_frame} &&
                    dut.pooled.tx_present[p] == retires_cell && (!retires_cell || dut.pooled.tx_qid[p] == active_frame.qid));
                assume (!accepted || (active_frame.present && active));
                a_tx_cell_release_spends_existing_credit: assert (!retires_cell || active_credit > 0);
                a_terminal_cell_spends_last_credit: assert (!retires_frame || active_credit == 1);
                a_tx_held_credit_transition: assert (total == ($past(rst_n) ? $past(next_total) : 0));
                if (CHECK_GROUP == 130 && p == 0)
                    c_bound_two_cell_credit_is_intact: cover (active_frame.present &&
                        active_frame.metadata.length == 72 && total == 2);
            end
        end
    end

    if (CHECK_GROUP inside {132, 218}) begin : g_full_tx_retirement_witness
        import tm_memory_tx_pkg::*;
        localparam admission_policy_t WITNESS_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [1:0] startup = 0;
        logic [5:0] sent;
        logic [2:0] accepted_before_hold;
        logic [N_TX-1:0][DATA_SLOTS-1:0] occupied;
        ingress_t source;
        wire tx_capture_t capture = dut.pooled.system.capture;
        wire tx_id_t destination = CHECK_GROUP == 218 ? egress_witness : '0;
        wire capture_here = capture.enable && capture.egress == destination;
        wire release_hold = (&occupied[destination]) && capture_here;

        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            for (genvar slot = 0; slot < DATA_SLOTS; slot++) begin : g_slot
                assign occupied[p][slot] = dut.pooled.system.controller.g_tx[p].slots.state[slot] != FREE;
            end
            if (CHECK_GROUP == 218 || p == 0)
                always @(posedge clk) if (history && active)
                    c_full_tx_due_capture_and_old_cell_retirement: cover (destination == tx_id_t'(p) && release_hold &&
                        dut.pooled.tx_present[p] && egress[p].valid && egress_ready[p]);
        end
        for (genvar p = 1; p < N_RX; p++) begin : g_idle_source
            always @(posedge clk) assume (ingress[p] == '0);
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            always @(posedge clk) assume (policy[q] == WITNESS_POLICY);
        end
        always_comb begin
            source = '0;
            if (active && sent < 41) begin
                source.valid = 1;
                source.metadata.length = sent < 17 ? 16'd129 : 16'd192;
                source.metadata.destination = 8'(destination);
                source.beat.last = sent == 16 || sent == 40;
                source.beat.keep = sent == 16 ? 8'h01 : 8'hff;
            end
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                sent <= '0;
                accepted_before_hold <= '0;
            end else begin
                if (source.valid && ingress_ready[0])
                    sent <= sent + 1'b1;
                if (egress[destination].valid && egress_ready[destination] && accepted_before_hold < 7)
                    accepted_before_hold <= accepted_before_hold + 1'b1;
            end
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy && ingress[0] == source);
            assume (egress_ready == (N_TX'(accepted_before_hold < 7 || release_hold) << destination));
            if (CHECK_GROUP == 218)
                assume (ram_data == '0);
        end
    end

    if (CHECK_GROUP inside {136, 137, 138}) begin : g_tx_physical_walk
        import tm_memory_tx_pkg::*;
        wire tx_issue_t issue = dut.pooled.system.issue;
        wire cell_lookup_t lookup = dut.pooled.system.tx_lookup;
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            `define TM20_WALK_READER dut.pooled.system.controller.g_tx[p].reader
            wire queue_binding_t first = dut.pooled.system.active_owner[p];
            wire queue_binding_t second = dut.pooled.system.next_owner[p];
            wire queue_binding_t binding = dut.pooled.system.binding[p];
            wire tm_scheduler_pkg::slot_index_t active_bank = dut.pooled.system.active_index[p];
            wire first_has_cells = first.present && `TM20_WALK_READER.traversal[active_bank].position < first.metadata.cells;
            wire tm_scheduler_pkg::slot_index_t read_bank = first_has_cells ? active_bank : ~active_bank;
            wire queue_binding_t selected_owner = first_has_cells ? first : second;
            wire cell_count_t position = `TM20_WALK_READER.traversal[read_bank].position;
            wire cell_id_t address = `TM20_WALK_READER.traversal[read_bank].address;
            wire reads = issue.enable && issue.egress == tx_id_t'(p);
            wire needs_link = int'(position) + 1 < int'(selected_owner.metadata.cells);

            always @(posedge clk) if (history && rst_n) begin
                a_issue_observes_the_old_physical_walk: assert (!reads || (selected_owner.present &&
                    {issue.cell_ref.address, issue.cell_ref.position} == {address, position}));
                a_nonterminal_lookup_reads_issued_address: assert (!reads || (lookup.enable == needs_link &&
                    (!needs_link || lookup.address == address)));
            end
            for (genvar s = 0; s < tm_scheduler_pkg::FRAME_SLOTS; s++) begin : g_bank
                wire binding_here = active && dut.pooled.system.binding_write[p][s];
                wire advance_here = reads && read_bank == tm_scheduler_pkg::slot_index_t'(s);
                wire cell_id_t bank_address = `TM20_WALK_READER.traversal[s].address;
                wire cell_count_t bank_position = `TM20_WALK_READER.traversal[s].position;
                always @(posedge clk) if (history && rst_n && $past(rst_n)) begin
                    a_tx_binding_starts_at_published_head: assert (!$past(binding_here) ||
                        (bank_address == $past(binding.metadata.first_cell) && bank_position == 0));
                    if ($past(advance_here && !binding_here)) begin
                        a_tx_physical_walk_advances_one_ordinal: assert (bank_position == $past(position) + 1'b1);
                        a_tx_pointer_follows_old_lookup: assert (bank_address ==
                            ($past(needs_link) ? $past(dut.pooled.system.tx_next) : $past(bank_address)));
                    end
                    if ($past(!binding_here && !advance_here))
                        a_unselected_physical_walk_is_stable: assert ($stable({bank_address, bank_position}));
                    if (CHECK_GROUP == 138 && p == 0 && s == 0)
                        c_legal_walk_uses_first_link: cover ($past(advance_here && needs_link) && bank_position == 1 &&
                            bank_address == $past(dut.pooled.system.tx_next));
                end
            end
            `undef TM20_WALK_READER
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

    if (CHECK_GROUP inside {5, 25, 36, 39, 40, 51, 68, 69, 70}) begin : g_composed_tx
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
        always @(posedge clk) if (history && !(CHECK_GROUP inside {69, 70}))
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

        if (CHECK_GROUP inside {5, 51, 68, 69, 70}) for (genvar p = 0; p < N_TX; p++) begin : g_lane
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

            if (CHECK_GROUP inside {68, 69, 70}) begin : g_owner_attributed_ring
                `define TM20_FORMAL_TX dut.pooled.system.controller.g_tx[p]
                wire queue_binding_t successor = dut.pooled.system.next_owner[p];
                wire queue_binding_t dispatch = dut.pooled.system.binding[p];
                wire tm_scheduler_pkg::slot_index_t active_bank = dut.pooled.system.active_index[p];
                cell_count_t first_issued, next_issued;
                int retired_cells, first_live, successor_beats;
                wire issue_first = reserve && owner.present && first_issued < owner.metadata.cells;
                wire issue_next = reserve && !issue_first;
                assign retired_cells = (packet_beats - remaining) / BEATS_PER_CELL;
                assign first_live = owner.present ? int'(first_issued) - retired_cells : 0;
                assign successor_beats = int'(dut.pooled.system.scheduler.scheduler.g_egress[p].frames.beats[~active_bank]);

                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        first_issued <= '0;
                        next_issued <= '0;
                    end else if (final_frame) begin
                        first_issued <= next_issued + cell_count_t'(issue_next);
                        next_issued <= '0;
                    end else begin
                        if (issue_first) first_issued <= first_issued + cell_count_t'(1);
                        if (issue_next) next_issued <= next_issued + cell_count_t'(1);
                    end
                end
                always @(posedge clk) if (history && rst_n) begin
                    // The queue caller must preserve the legal published shape.
                    if (dispatch.present)
                        assume (legal_published_shape(int'(dispatch.metadata.length), dispatch.metadata.cells));
                    a_active_has_legal_shape: assert (!owner.present ||
                        (legal_published_shape(int'(owner.metadata.length), owner.metadata.cells) &&
                         remaining > 0 && remaining <= packet_beats));
                    a_word_position_matches_frame_progress: assert (!owner.present ||
                        int'(accepted_position) == (packet_beats - remaining) % BEATS_PER_CELL);
                    a_idle_lane_at_first_beat: assert (owner.present || accepted_position == 0);
                    a_last_offer_matches_frame_progress: assert (!egress[p].valid ||
                        egress[p].beat.last == (remaining == 1));
                    a_successor_has_legal_shape: assert (!successor.present ||
                        (owner.present && legal_published_shape(int'(successor.metadata.length), successor.metadata.cells) &&
                         successor_beats == (int'(successor.metadata.length) + 7) / 8));
                    a_binding_uses_empty_successor: assert (!dispatch.present || !successor.present);
                    a_active_walk_position: assert (!owner.present ||
                        (`TM20_FORMAL_TX.reader.traversal[active_bank].position == first_issued &&
                         retired_cells <= int'(first_issued) && first_issued <= owner.metadata.cells));
                    a_successor_walk_position: assert (!successor.present ||
                        (`TM20_FORMAL_TX.reader.traversal[~active_bank].position == next_issued &&
                         next_issued <= successor.metadata.cells));
                    a_no_issued_cells_without_owner: assert ((owner.present || first_issued == 0) &&
                        (successor.present || next_issued == 0));
                    a_prefetch_follows_active_reads: assert (next_issued == 0 ||
                        (owner.present && first_issued == owner.metadata.cells));
                    a_outstanding_and_buffered_cells_have_roles: assert (int'(count) == first_live + int'(next_issued));
                    a_issue_identifies_old_frame_role: assert (!reserve ||
                        (issue_first ? (issue.cell_ref.desc == owner.desc && issue.cell_ref.position == first_issued) :
                         (successor.present && issue.cell_ref.desc == successor.desc && issue.cell_ref.position == next_issued)));
                    a_terminal_uses_final_active_cell: assert (!final_frame || first_live == 1);
                    a_physical_head_names_active_owner: assert (!eligible ||
                        (first_live > 0 && expected_owner[read_head].desc == owner.desc &&
                         int'(expected_owner[read_head].position) == retired_cells));
                    a_terminal_return_has_active_descriptor: assert (!final_frame || dut.pooled.tx_desc[p] == owner.desc);
                    a_cell_return_has_active_queue: assert (!final_cell || dut.pooled.tx_qid[p] == owner.qid);
                    if (CHECK_GROUP == 68 || p == 0)
                        c_accepted_active_terminal: cover (final_frame && expected_owner[read_head].desc == owner.desc);
                end
                for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_role
                    int distance;
                    assign distance = (s + DATA_SLOTS - int'(read_head)) % DATA_SLOTS;
                    always @(posedge clk) if (history && rst_n && distance < int'(count)) begin
                        a_ordered_slot_role: assert (distance < first_live ?
                            (expected_owner[s].desc == owner.desc &&
                             int'(expected_owner[s].position) == retired_cells + distance) :
                            (expected_owner[s].desc == successor.desc &&
                             int'(expected_owner[s].position) == distance - first_live));
                    end
                end
                `undef TM20_FORMAL_TX
            end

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
                if (!(CHECK_GROUP inside {69, 70})) begin
                    c_tx_full_due_retire: cover (int'(count) == DATA_SLOTS && final_cell &&
                                                due.valid && due.port == tx_id_t'(p));
                    c_tx_held_final: cover (egress[p].valid && !egress_ready[p] && egress[p].beat.last);
                end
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
                if (CHECK_GROUP inside {51, 68, 69, 70}) begin : g_occupancy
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

    if (CHECK_GROUP inside {144, 145}) begin : g_resource_lifetime_witness
        localparam admission_policy_t POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        for (genvar q = 0; q < N_Q; q++) begin : g_policy
            always @(posedge clk) assume (policy[q] == POLICY);
        end
        always @(posedge clk)
            assume (run_enable == rst_n && !dynamic_policy && (&egress_ready));

        if (CHECK_GROUP == 144) begin : g_early_reuse
            localparam int FIRST_EPOCH = 6;
            localparam int SECOND_EPOCH = 54;
            logic [6:0] cycle = 0;
            logic saw_first_return, saw_early_reuse;
            cell_id_t first_returned_cell, earlier_generation_cell;
            desc_id_t first_returned_desc, earlier_generation_desc;
            ingress_t prefix_source, successor_source;
            wire first_return = dut.cleanup_present && dut.cleanup_has_cell && !dut.cleanup_done;
            wire terminal_return = dut.cleanup_present && dut.cleanup_has_cell && dut.cleanup_done;
            wire early_reuse = saw_first_return && terminal_return &&
                dut.cleanup_desc == first_returned_desc && dut.cleanup_cell != first_returned_cell &&
                ram_write.enable && ram_write.address == first_returned_cell;
            int epoch_edge;
            always_comb begin
                epoch_edge = int'(cycle) - (cycle < SECOND_EPOCH ? FIRST_EPOCH : SECOND_EPOCH);
                prefix_source = '0;
                successor_source = '0;
                // Two complete prefix cells precede the early terminator.
                if (epoch_edge inside {[0:15]} || epoch_edge == 25) begin
                    prefix_source.valid = 1;
                    prefix_source.metadata.length = 16'd192;
                    prefix_source.beat.keep = 8'hff;
                    prefix_source.beat.last = epoch_edge == 25;
                end
                // The second ingress closes one edge after the terminator.
                if (epoch_edge inside {[18:24]} || epoch_edge == 26) begin
                    successor_source.valid = 1;
                    successor_source.metadata.length = 16'd60;
                    successor_source.metadata.destination = 8'd1;
                    successor_source.beat.keep = epoch_edge == 26 ? 8'h0f : 8'hff;
                    successor_source.beat.last = epoch_edge == 26;
                end
            end

            always @(posedge clk) begin
                if (cycle != '1)
                    cycle <= cycle + 1'b1;
                assume (rst_n == (cycle >= 2));
                assume (ingress[0] == prefix_source && ingress[1] == successor_source);
                if (active) begin
                    c_reuses_reclaimed_head_before_old_descriptor_release: cover (early_reuse);
                    c_repeats_physical_cell_and_descriptor_turnover: cover (early_reuse && saw_early_reuse &&
                        first_returned_cell == earlier_generation_cell && first_returned_desc == earlier_generation_desc);
                end
            end
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    saw_first_return <= 0;
                    saw_early_reuse <= 0;
                end else begin
                    if (first_return) begin
                        saw_first_return <= 1;
                        first_returned_cell <= dut.cleanup_cell;
                        first_returned_desc <= dut.cleanup_desc;
                    end else if (terminal_return) begin
                        saw_first_return <= 0;
                    end
                    if (early_reuse) begin
                        saw_early_reuse <= 1;
                        earlier_generation_cell <= first_returned_cell;
                        earlier_generation_desc <= first_returned_desc;
                    end
                end
            end
            for (genvar p = 2; p < N_RX; p++) begin : g_idle
                always @(posedge clk) assume (ingress[p] == '0);
            end
        end else begin : g_reset_recovery
            logic [1:0] startup = 0;
            logic [1:0] reset_phase = 0;
            logic [3:0] sent;
            logic read_cancelled = 0;
            ingress_t source;

            always_comb begin
                source = '0;
                if (active && sent < 8) begin
                    source.valid = 1;
                    source.metadata.length = 16'd64;
                    source.metadata.tag_value = reset_phase == 3 ? 16'h1234 : 16'h4321;
                    source.beat.data = reset_phase == 3 ? 64'h1234 : 64'h4321;
                    source.beat.keep = 8'hff;
                    source.beat.last = sent == 7;
                end
            end

            always @(posedge clk or negedge rst_n)
                if (!rst_n)
                    sent <= '0;
                else if (source.valid && ingress_ready[0])
                    sent <= sent + 1'b1;

            always @(posedge clk) begin
                if (startup != 2)
                    startup <= startup + 1'b1;
                // Take two reset edges after the first actual read issue.
                if (startup == 2 && reset_phase != 3 && (reset_phase != 0 || ram_read.enable))
                    reset_phase <= reset_phase + 1'b1;
                assume (rst_n == (startup == 2 && (reset_phase == 0 || reset_phase == 3)));
                assume (ingress[0] == source);
                if (history && !rst_n && $past(rst_n && ram_read.enable))
                    read_cancelled <= 1;
                c_reset_with_outstanding_read_and_new_terminal_delivery: cover (
                    read_cancelled && reset_phase == 3 && active && egress[0].valid && egress[0].beat.last &&
                    egress[0].tag_value == 16'h1234 && dut.pooled.tx_present[0] && dut.pooled.tx_final[0]);
            end
            for (genvar p = 1; p < N_RX; p++) begin : g_idle
                always @(posedge clk) assume (ingress[p] == '0);
            end
        end
    end
