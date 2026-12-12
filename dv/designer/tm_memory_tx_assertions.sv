module tm_tx_arbiter_checks #(
    parameter int N_TX = 4,
    parameter type tx_id_t = logic
) (
    input logic clk, rst_n,
    input logic [N_TX-1:0] eligible, grant,
    input tx_id_t cursor
);
    logic [N_TX-1:0] expected;
    tx_id_t after_grant;
    always_comb begin
        expected = '0;
        after_grant = cursor;
        for (int offset = 0; offset < N_TX; offset++) begin
            if (expected == '0 && eligible[(int'(cursor) + offset) % N_TX]) begin
                expected[(int'(cursor) + offset) % N_TX] = 1'b1;
                after_grant = tx_id_t'((int'(cursor) + offset + 1) % N_TX);
            end
        end
    end
    mem08_one_issue: assert property (@(posedge clk) $onehot0(grant));
    mem08_first_eligible: assert property (@(posedge clk) disable iff (!rst_n) grant == expected);
    mem08_advance_or_hold: assert property (@(posedge clk) disable iff (!rst_n)
        1'b1 |=> cursor == $past(after_grant));
    mem08_reset_cursor: assert property (@(posedge clk) !rst_n |=> cursor == '0);
endmodule

module tm_tx_slot_checks (
    input logic clk, rst_n, issue, capture, retire,
    input tm_memory_tx_pkg::data_slot_t capture_slot,
    input logic [tm_memory_tx_pkg::DATA_SLOTS-1:0] insert, consume,
    input tm_memory_tx_pkg::slot_state_t [tm_memory_tx_pkg::DATA_SLOTS-1:0] state
);
    import tm_memory_tx_pkg::*;
    logic [DATA_SLOTS-1:0] free_slots, pending_slots, buffered_slots;
    for (genvar slot = 0; slot < DATA_SLOTS; slot++) begin : g_slot
        assign free_slots[slot] = state[slot] == FREE;
        assign pending_slots[slot] = state[slot] == OUTSTANDING;
        assign buffered_slots[slot] = state[slot] == BUFFERED;
        tm_reserve_old_free: assert property (@(posedge clk) disable iff (!rst_n)
            issue && insert[slot] |-> free_slots[slot]);
        tm_consume_buffered: assert property (@(posedge clk) disable iff (!rst_n)
            retire && consume[slot] |-> buffered_slots[slot]);
        tm_reserve_once: assert property (@(posedge clk) disable iff (!rst_n)
            issue && insert[slot] |=> pending_slots[slot]);
        tm_capture_once: assert property (@(posedge clk) disable iff (!rst_n)
            capture && capture_slot == data_slot_t'(slot) |=> buffered_slots[slot]);
        tm_retire_once: assert property (@(posedge clk) disable iff (!rst_n)
            retire && consume[slot] |=> free_slots[slot]);
    end
    tm_slot_conservation: assert property (@(posedge clk) disable iff (!rst_n)
        $countones(free_slots) + $countones(pending_slots) + $countones(buffered_slots) == DATA_SLOTS &&
        $onehot(insert) && $onehot(consume));
    tm_capture_live_slot: assert property (@(posedge clk) disable iff (!rst_n)
        capture |-> capture_slot < data_slot_t'(DATA_SLOTS) && pending_slots[capture_slot]);
endmodule

module tm_tx_boundary_checks #(
    parameter int N_TX = 4,
    parameter int LATENCY = 1,
    parameter type binding_t = logic,
    parameter type egress_t = logic,
    parameter type issue_t = logic,
    parameter type capture_t = logic,
    parameter type read_t = logic,
    parameter type write_t = logic,
    parameter type append_t = logic,
    parameter type lookup_t = logic
) (
    input logic clk, rst_n, enabled,
    input logic [N_TX-1:0] grant, ready, tx_present, tx_final, cell_final, head_buffered,
    input egress_t [N_TX-1:0] egress,
    input binding_t [N_TX-1:0] active_owner,
    input tm_scheduler_pkg::tx_accept_t [N_TX-1:0] accept,
    input issue_t issue,
    input capture_t capture,
    input read_t read_command,
    input write_t write_command,
    input append_t append,
    input lookup_t abort_lookup
);
    logic [LATENCY-1:0] history;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            history <= '0;
        else
            history <= (history << 1) | LATENCY'(1);
    end

    tm_one_read: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot0(grant) && (|grant) == read_command.enable && read_command.enable == issue.enable);
    tm_ram_distinct_ports: assert property (@(posedge clk) disable iff (!rst_n)
        read_command.enable && write_command.enable |-> read_command.address != write_command.address);
    tm_append_committed_write: assert property (@(posedge clk) disable iff (!rst_n)
        append.enable |-> write_command.enable && append.successor == write_command.address &&
                          append.predecessor != append.successor);
    tm_no_stale_capture: assert property (@(posedge clk) disable iff (!rst_n)
        capture.enable |-> history[LATENCY-1] && $past(issue.enable, LATENCY));
    tm_route_exact_latency: assert property (@(posedge clk) disable iff (!rst_n)
        history[LATENCY-1] |-> capture.enable == $past(issue.enable, LATENCY) &&
        (!capture.enable || (capture.egress == $past(issue.egress, LATENCY) &&
                             capture.slot == $past(issue.slot, LATENCY))));
    tm_reset_suppression: assert property (@(posedge clk)
        !rst_n |-> !read_command.enable && !write_command.enable && !capture.enable &&
                  !append.enable && !abort_lookup.enable && tx_present == '0 && tx_final == '0);

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_egress
        mem09_first_eligible: assert property (@(posedge clk)
            egress[lane].valid == (enabled && active_owner[lane].present && head_buffered[lane]));
        mem09_held_offer: assert property (@(posedge clk) disable iff (!rst_n)
            egress[lane].valid && !ready[lane] |=> $stable(egress[lane]));
        tm_returns_accepted: assert property (@(posedge clk) disable iff (!rst_n)
            accept[lane].beat == (egress[lane].valid && ready[lane]) &&
            tx_final[lane] == (accept[lane].beat && egress[lane].beat.last) &&
            tx_present[lane] == cell_final[lane] &&
            (!tx_present[lane] || accept[lane].beat) &&
            (!tx_final[lane] || tx_present[lane]));
    end
endmodule

bind tm_read_arbiter tm_tx_arbiter_checks #(.N_TX(N_TX), .tx_id_t(tx_id_t)) designer_checks (.*);
bind tm_tx_slots tm_tx_slot_checks designer_checks (.*);
bind tm_memory_tx tm_tx_boundary_checks #(
    .N_TX(N_TX), .LATENCY(MEM_RD_LATENCY), .binding_t(queue_binding_t), .egress_t(egress_t),
    .issue_t(tx_issue_t), .capture_t(tx_capture_t), .read_t(payload_read_t),
    .write_t(payload_write_t), .append_t(cell_append_t), .lookup_t(cell_lookup_t)
) designer_checks (
    .clk, .rst_n, .enabled, .grant, .ready(egress_ready), .tx_present, .tx_final, .cell_final,
    .head_buffered, .egress, .active_owner, .accept, .issue, .capture,
    .read_command(ram_read), .write_command(ram_write), .append(link_append), .abort_lookup
);
