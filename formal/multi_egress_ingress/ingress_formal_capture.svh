    if (CHECK_GROUP inside {15, 210, 211}) begin : g_capture_fifo
        localparam bit STEP = CHECK_GROUP == 210;
        localparam bit RESET_BASE = CHECK_GROUP == 211;
        `define TM20_CAPTURE_STATE(label, predicate) \
            if (STEP && !history) assume (predicate); else label: assert (predicate);
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_CAPTURE_LANE dut.rx.g_ingress[p].lane
            capture_entry_t oldest, second, incoming;
            logic [1:0] count;
            logic next_capture_first, next_service_first;
            logic accepted, popped;

            assign accepted = ingress[p].valid && ingress_ready[p];
            assign popped = `TM20_CAPTURE_LANE.service_pop;
            assign incoming = '{first: next_capture_first, beat: ingress[p].beat, metadata: ingress[p].metadata};

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    oldest <= '0;
                    second <= '0;
                    count <= '0;
                    next_capture_first <= 1;
                    next_service_first <= 1;
                end else begin
                    count <= count + 2'(accepted) - 2'(popped);
                    if (popped) begin
                        next_service_first <= oldest.beat.last;
                        if (count == 2)
                            oldest <= second;
                    end
                    if (accepted) begin
                        next_capture_first <= ingress[p].beat.last;
                        if (count == 0 || (count == 1 && popped))
                            oldest <= incoming;
                        else
                            second <= incoming;
                    end
                end
            end

            // All payload bits and frame flags belong to the same old
            // FIFO record. Prove this relation at actual reset and across
            // an arbitrary old edge, including pop and capture together.
            always @(posedge clk) if (rst_n && (history || STEP) && (!RESET_BASE || !$past(rst_n))) begin
                `TM20_CAPTURE_STATE(a_capture_depth_tracks_handshakes, `TM20_CAPTURE_LANE.capture_count_q == count && count <= 2)
                `TM20_CAPTURE_STATE(a_capture_pointer_distance, 1'(`TM20_CAPTURE_LANE.capture_tail_q -
                                                        `TM20_CAPTURE_LANE.capture_head_q) == 1'(count))
                `TM20_CAPTURE_STATE(a_capture_framing, `TM20_CAPTURE_LANE.capture_first_q == next_capture_first)
                `TM20_CAPTURE_STATE(a_service_framing, `TM20_CAPTURE_LANE.service_first_q == next_service_first)
                `TM20_CAPTURE_STATE(a_empty_framing_agrees, count != 0 || next_capture_first == next_service_first)
                `TM20_CAPTURE_STATE(a_oldest_matches_service_phase, count == 0 || oldest.first == next_service_first)
                `TM20_CAPTURE_STATE(a_second_follows_oldest, count != 2 || second.first == oldest.beat.last)
                `TM20_CAPTURE_STATE(a_tail_determines_capture_phase, count == 0 ||
                    next_capture_first == (count == 1 ? oldest.beat.last : second.beat.last))
                `TM20_CAPTURE_STATE(a_capture_oldest_record, count == 0 || `TM20_CAPTURE_LANE.head == oldest)
                `TM20_CAPTURE_STATE(a_capture_second_record, count != 2 ||
                    `TM20_CAPTURE_LANE.capture_mem[1'(~`TM20_CAPTURE_LANE.capture_head_q)] == second)
                if (RESET_BASE)
                    c_capture_reset_restarts_empty: cover (count == 0 && next_capture_first && next_service_first);
            end
            always @(posedge clk) if (rst_n && (history || STEP) && !RESET_BASE) begin
                a_capture_pulse: assert (capture_push[p] == accepted);
                a_capture_ready_below_full: assert (!active || count == 2 || ingress_ready[p]);
                a_capture_ready_with_space: assert (!ingress_ready[p] || (active && (count < 2 || popped)));
                a_no_capture_bypass: assert (!popped || (active && count != 0));
                a_serviced_head_matches_service_phase: assert (!popped ||
                    `TM20_CAPTURE_LANE.head.first == `TM20_CAPTURE_LANE.service_first_q);
                c_full_capture: cover (count == 2);
                c_old_pop_while_capturing: cover (popped && accepted);
                c_service_crosses_frame_boundary: cover (popped && count == 2 && oldest.beat.last && second.first);
            end
            `undef TM20_CAPTURE_LANE
        end
        `undef TM20_CAPTURE_STATE
    end

    if (CHECK_GROUP == 34) begin : g_production_capture_full
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            wire full = dut.rx.g_ingress[p].lane.capture_count_q == 2;
            wire pop = dut.rx.g_ingress[p].lane.service_pop;
            always @(posedge clk) if (history && rst_n) begin
                // This covers the selected production alternative. The generic
                // capture FIFO property continues to accept legal exchange.
                a_declines_full_exchange: assert (!full || (!ingress_ready[p] && !capture_push[p]));
                c_active_full_head_pops_with_offer: cover (active && full && pop && ingress[p].valid);
                c_active_full_head_pops_without_offer: cover (active && full && pop && !ingress[p].valid);
            end
        end
    end
