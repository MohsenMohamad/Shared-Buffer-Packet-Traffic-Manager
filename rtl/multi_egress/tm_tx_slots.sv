module tm_tx_slots #(
    parameter type payload_t = logic,
    parameter type tx_cell_t = logic
) (
    input logic clk, rst_n,
    input logic issue, capture, retire,
    input tm_memory_tx_pkg::data_slot_t capture_slot,
    input tx_cell_t issue_cell,
    input payload_t capture_data,
    output logic has_credit, head_buffered,
    output tm_memory_tx_pkg::data_slot_t issue_slot,
    output tx_cell_t head_cell,
    output payload_t head_data
);
    import tm_memory_tx_pkg::*;

    slot_state_t [DATA_SLOTS-1:0] state;
    tx_cell_t [DATA_SLOTS-1:0] cell_ref;
    payload_t [DATA_SLOTS-1:0] payload;
    logic [DATA_SLOTS-1:0] insert, consume;

    // Every read reserves in frame and cell order. A ring with separate
    // issue and retirement positions preserves that order across captures.
    always_comb begin
        has_credit = 1'b0;
        head_buffered = 1'b0;
        issue_slot = '0;
        head_cell = '0;
        head_data = '0;
        for (int slot = 0; slot < DATA_SLOTS; slot++) begin
            if (insert[slot]) begin
                has_credit = state[slot] == FREE;
                issue_slot = data_slot_t'(slot);
            end
            if (consume[slot]) begin
                head_buffered = state[slot] == BUFFERED;
                head_cell |= cell_ref[slot];
                head_data |= payload[slot];
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            insert <= DATA_SLOTS'(1);
            consume <= DATA_SLOTS'(1);
        end else begin
            if (issue)
                insert <= {insert[DATA_SLOTS-2:0], insert[DATA_SLOTS-1]};
            if (retire)
                consume <= {consume[DATA_SLOTS-2:0], consume[DATA_SLOTS-1]};
        end
    end

    for (genvar slot = 0; slot < DATA_SLOTS; slot++) begin : g_slot
        logic reserve_here, capture_here, retire_here;
        assign reserve_here = issue && insert[slot];
        assign capture_here = capture && capture_slot == data_slot_t'(slot);
        assign retire_here = retire && consume[slot];

        // The three actions name different pre-edge states. Independent
        // slots can reserve, capture and retire simultaneously.
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                state[slot] <= FREE;
            else begin
                unique case (1'b1)
                    reserve_here: state[slot] <= OUTSTANDING;
                    capture_here: state[slot] <= BUFFERED;
                    retire_here: state[slot] <= FREE;
                    default: ;
                endcase
            end
        end

        always_ff @(posedge clk) begin
            if (reserve_here)
                cell_ref[slot] <= issue_cell;
            if (capture_here)
                payload[slot] <= capture_data;
        end
    end
endmodule
