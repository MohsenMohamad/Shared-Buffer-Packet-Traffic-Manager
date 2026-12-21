    if (CHECK_GROUP inside {5, 25}) begin : g_composed_tx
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

        if (CHECK_GROUP == 25) begin : g_due_destination
            for (genvar p = 0; p < N_TX; p++) begin : g_lane
                for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_slot
                    always @(posedge clk) if (history && rst_n)
                        a_due_writes_only_expected_slot: assert (
                            dut.pooled.system.controller.g_tx[p].slots.g_slot[s].capture_here ==
                            (due.valid && due.port == tx_id_t'(p) && due.slot == data_slot_t'(s)));
                end
            end
        end

        if (CHECK_GROUP == 5) for (genvar p = 0; p < N_TX; p++) begin : g_lane
            `define TM20_FORMAL_SLOTS dut.pooled.system.controller.g_tx[p].slots
            slot_state_t [DATA_SLOTS-1:0] expected_state;
            tx_cell_t [DATA_SLOTS-1:0] expected_owner;
            data_slot_t [DATA_SLOTS-1:0] in_order;
            data_slot_t read_head, write_tail;
            localparam int COUNT_WIDTH = $clog2(DATA_SLOTS + 1);
            logic [COUNT_WIDTH-1:0] count;
            logic accepted, final_frame, final_cell, reserve, eligible;
            queue_binding_t owner;
            int remaining, packet_beats;

            assign owner = dut.pooled.system.active_owner[p];
            assign remaining = int'(dut.pooled.system.remaining[p]);
            assign packet_beats = (int'(owner.metadata.length) + 7) / 8;
            assign eligible = active && owner.present && count != 0 &&
                expected_state[in_order[read_head]] == BUFFERED;
            assign accepted = egress[p].valid && egress_ready[p];
            assign final_frame = accepted && remaining == 1;
            assign final_cell = accepted && (final_frame || (packet_beats - remaining) % 8 == 7);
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
                a_tx_return_owner: assert (!final_cell ||
                    (dut.pooled.tx_cell[p] == expected_owner[in_order[read_head]].address &&
                     dut.pooled.tx_desc[p] == owner.desc && dut.pooled.tx_qid[p] == owner.qid &&
                     expected_owner[in_order[read_head]].desc == owner.desc));
                a_tx_hold: assert (!$past(rst_n && egress[p].valid && !egress_ready[p]) ||
                                   egress[p] == $past(egress[p]));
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
                    a_tx_capture_payload: assert (expected_state[s] != BUFFERED ||
                                                    `TM20_FORMAL_SLOTS.payload[s] == due_data);
                end
            end
            `undef TM20_FORMAL_SLOTS
        end
    end
