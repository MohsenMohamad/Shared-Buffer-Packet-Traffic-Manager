    if (CHECK_GROUP inside {9, 10}) begin : g_staging_ownership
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

            if (CHECK_GROUP == 9) begin : g_ring
                always @(posedge clk) if (history && rst_n) begin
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
            end else begin : g_suffix
                int receiving_entries;
                logic receiving_context, contiguous_suffix;
                always_comb begin
                    receiving_context = !`TM20_STAGE_LANE.service_first_q && !`TM20_STAGE_LANE.drain_q;
                    receiving_entries = 0;
                    contiguous_suffix = 1;
                    for (int offset = 0; offset < RX_STAGING_CELLS; offset++) begin
                        logic [POINTER_WIDTH-1:0] address;
                        logic same_owner;
                        address = `TM20_STAGE_LANE.stage_head_q + POINTER_WIDTH'(offset);
                        same_owner = receiving_context &&
                            `TM20_STAGE_LANE.stage_metadata[address].slot == `TM20_STAGE_LANE.receiving_slot_q;
                        if (offset < int'(`TM20_STAGE_LANE.closed_q)) begin
                            receiving_entries += int'(same_owner);
                            contiguous_suffix &= same_owner == (offset >= int'(`TM20_STAGE_LANE.closed_q) -
                                int'(`TM20_STAGE_LANE.receiving_closed_q));
                        end
                    end
                end
                always @(posedge clk) if (history && rst_n) begin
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
                    c_drain_with_old_write: cover (`TM20_STAGE_LANE.drain_q && `TM20_STAGE_LANE.write_take);
                end
            end
            `undef TM20_STAGE_LANE
        end
    end
