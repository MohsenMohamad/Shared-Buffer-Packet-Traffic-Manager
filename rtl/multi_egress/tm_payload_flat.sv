module tm_payload_flat #(
    parameter int N_CELL = 1024,
    parameter int CELL_W = 512,
    parameter type payload_read_t = logic,
    parameter type payload_write_t = logic
) (
    input logic clk,
    input payload_read_t read_command,
    input payload_write_t write_command,
    output logic [CELL_W-1:0] read_data
);
    logic [CELL_W-1:0] cells [N_CELL];

    always_ff @(posedge clk) begin
        if (write_command.enable)
            cells[write_command.address] <= write_command.data;
        if (read_command.enable)
            read_data <= cells[read_command.address];
    end
endmodule
