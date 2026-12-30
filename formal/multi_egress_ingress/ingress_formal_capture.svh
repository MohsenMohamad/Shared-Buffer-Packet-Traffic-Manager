    if (CHECK_GROUP == 15) begin : g_capture_fifo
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

            always @(posedge clk) if (history && rst_n) begin
                a_capture_depth_tracks_handshakes: assert (`TM20_CAPTURE_LANE.capture_count_q == count && count <= 2);
                a_capture_pointer_distance: assert (1'(`TM20_CAPTURE_LANE.capture_tail_q -
                                                        `TM20_CAPTURE_LANE.capture_head_q) == 1'(count));
                a_capture_pulse: assert (capture_push[p] == accepted);
                a_capture_ready_below_full: assert (!active || count == 2 || ingress_ready[p]);
                a_capture_ready_with_space: assert (!ingress_ready[p] || (active && (count < 2 || popped)));
                a_no_capture_bypass: assert (!popped || (active && count != 0));
                a_capture_framing: assert (`TM20_CAPTURE_LANE.capture_first_q == next_capture_first);
                a_service_framing: assert (`TM20_CAPTURE_LANE.service_first_q == next_service_first);
                a_empty_framing_agrees: assert (count != 0 || next_capture_first == next_service_first);
                a_oldest_matches_service_phase: assert (count == 0 || oldest.first == next_service_first);
                a_second_follows_oldest: assert (count != 2 || second.first == oldest.beat.last);
                a_tail_determines_capture_phase: assert (count == 0 ||
                    next_capture_first == (count == 1 ? oldest.beat.last : second.beat.last));
                a_serviced_head_matches_service_phase: assert (!popped ||
                    `TM20_CAPTURE_LANE.head.first == `TM20_CAPTURE_LANE.service_first_q);
                if (count != 0)
                    a_capture_oldest_record: assert (`TM20_CAPTURE_LANE.head == oldest);
                if (count == 2)
                    a_capture_second_record: assert (`TM20_CAPTURE_LANE.capture_mem[1'(~`TM20_CAPTURE_LANE.capture_head_q)]
                                                     == second);
                c_full_capture: cover (count == 2);
                c_old_pop_while_capturing: cover (popped && accepted);
                c_service_crosses_frame_boundary: cover (popped && count == 2 && oldest.beat.last && second.first);
            end
            `undef TM20_CAPTURE_LANE
        end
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
