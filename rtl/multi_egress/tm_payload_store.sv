module tm_payload_store #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_payload_ports.svh"
`undef TM_MULTI_ANSI_TYPES
    localparam int READ_LATENCY = MEM_RD_LATENCY
) (
    input logic clk,
    input payload_read_t read_command,
    input payload_write_t write_command,
    output cell_payload_t read_data
);
`include "tm_multi_validate.svh"

    if (READ_LATENCY == 1) begin : g_flat
        tm_payload_flat #(
            .N_CELL(N_CELL), .CELL_W(CELL_W),
            .payload_read_t(payload_read_t), .payload_write_t(payload_write_t)
        ) store (.clk, .read_command, .write_command, .read_data);
    end else begin : g_banked
        tm_payload_banked #(
            .N_CELL(N_CELL), .CELL_W(CELL_W),
            .payload_read_t(payload_read_t), .payload_write_t(payload_write_t)
        ) store (.clk, .read_command, .write_command, .read_data);
    end
endmodule
