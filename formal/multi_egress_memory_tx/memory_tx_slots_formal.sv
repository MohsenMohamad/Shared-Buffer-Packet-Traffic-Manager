// This partition keeps all six physical slots and an independent ordered
// list of reservations. Neither head visibility nor credit drives the caller.
module memory_tx_slots_formal #(
    parameter int PROFILE = 0,
    parameter int MEM_RD_LATENCY = 1,
    localparam int LATENCY = MEM_RD_LATENCY
)(
    input logic clk, rst_n, unread, ready, read_bit, cell_token
);
    import tm_memory_tx_pkg::*;
    logic sampled = 0;
    logic [2:0] count;
    data_slot_t [5:0] ordered_slots;
    slot_state_t [5:0] state;
    logic [5:0] expected_payload, expected_cell;
    logic [LATENCY-1:0] live, response_bit;
    data_slot_t [LATENCY-1:0] due_slot;
    data_slot_t selected;
    logic issue, retire, credit, head_buffered, head_data, head_cell;
    logic buffered;

    assign issue = rst_n && unread && count < 6;
    assign buffered = count != 0 && state[ordered_slots[0]] == BUFFERED;
    assign retire = rst_n && buffered && ready;

    tm_tx_slots #(.payload_t(logic), .tx_cell_t(logic)) dut (
        .clk, .rst_n, .issue, .capture(rst_n && live[LATENCY-1]), .retire,
        .capture_slot(due_slot[LATENCY-1]), .issue_cell(cell_token),
        .capture_data(response_bit[LATENCY-1]), .has_credit(credit),
        .head_buffered, .issue_slot(selected), .head_cell, .head_data
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            count <= 0;
            ordered_slots <= '0;
            live <= '0;
            due_slot <= '0;
            response_bit <= '0;
        end else begin
            if (retire) ordered_slots <= ordered_slots >> 3;
            if (issue) ordered_slots[count-3'(retire)] <= selected;
            count <= count + 3'(issue) - 3'(retire);
            live[0] <= issue;
            due_slot[0] <= selected;
            response_bit[0] <= read_bit;
            for (int index = 1; index < LATENCY; index++) begin
                live[index] <= live[index-1];
                due_slot[index] <= due_slot[index-1];
                response_bit[index] <= response_bit[index-1];
            end
        end
    end

    always @(posedge clk) begin
        sampled <= 1;
        if (!sampled) assume (!rst_n);
        else begin
            a_credit: assert (credit == (count < 6));
            a_index: assert (!issue || (selected < 6 && state[selected] == FREE));
            a_head: assert (head_buffered == buffered &&
                (!buffered || (head_data == expected_payload[ordered_slots[0]] &&
                               head_cell == expected_cell[ordered_slots[0]])));
            c_exchange: cover (issue && live[LATENCY-1] && retire);
            if (PROFILE == 0) c_full_with_unread: cover (rst_n && count == 6 && unread);
        end
    end

    for (genvar slot = 0; slot < 6; slot++) begin : g_slot
        logic reserve_here, fill_here, retire_here;
        assign reserve_here = issue && selected == data_slot_t'(slot);
        assign fill_here = rst_n && live[LATENCY-1] && due_slot[LATENCY-1] == data_slot_t'(slot);
        assign retire_here = retire && ordered_slots[0] == data_slot_t'(slot);

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) state[slot] <= FREE;
            else if (reserve_here) state[slot] <= OUTSTANDING;
            else if (fill_here) state[slot] <= BUFFERED;
            else if (retire_here) state[slot] <= FREE;
        end

        always @(posedge clk) begin
            if (reserve_here) expected_cell[slot] <= cell_token;
            if (fill_here) expected_payload[slot] <= response_bit[LATENCY-1];
            if (sampled) begin
                a_states: assert (dut.state[slot] == state[slot]);
                a_writes: assert (dut.g_slot[slot].reserve_here == reserve_here &&
                    dut.g_slot[slot].capture_here == fill_here &&
                    dut.g_slot[slot].retire_here == retire_here);
                a_disjoint: assert ($onehot0({reserve_here, fill_here, retire_here}));
                a_valid_capture: assert (!fill_here || state[slot] == OUTSTANDING);
                a_payload: assert (state[slot] != BUFFERED ||
                    dut.payload[slot] == expected_payload[slot]);
                a_cell_reference: assert (state[slot] == FREE ||
                    dut.cell_ref[slot] == expected_cell[slot]);
            end
        end
    end
endmodule
