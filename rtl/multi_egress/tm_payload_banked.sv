module tm_payload_banked #(
    parameter int N_CELL = 1024,
    parameter int CELL_W = 512,
    parameter type payload_read_t = logic,
    parameter type payload_write_t = logic,
    localparam int BANKS = 2,
    localparam int ROWS = N_CELL / BANKS,
    localparam type row_t = logic [$clog2(ROWS)-1:0]
) (
    input logic clk,
    input payload_read_t read_command,
    input payload_write_t write_command,
    output logic [CELL_W-1:0] read_data
);
    logic [CELL_W-1:0] bank_data [BANKS];
    logic read_bank;

    // Low address bit selects the bank. Both banks register their row in
    // parallel; the second stage uses the bank bit from that same command.
    for (genvar bank = 0; bank < BANKS; bank++) begin : g_bank
        logic [CELL_W-1:0] cells [ROWS];

        always_ff @(posedge clk) begin
            if (write_command.enable && write_command.address[0] == 1'(bank))
                cells[row_t'(write_command.address >> 1)] <= write_command.data;
            if (read_command.enable)
                bank_data[bank] <= cells[row_t'(read_command.address >> 1)];
        end
    end

    always_ff @(posedge clk) begin
        if (read_command.enable)
            read_bank <= read_command.address[0];
        read_data <= bank_data[read_bank];
    end
endmodule
