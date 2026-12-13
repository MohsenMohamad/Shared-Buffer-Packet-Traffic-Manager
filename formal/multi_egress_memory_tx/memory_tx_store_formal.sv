// One symbolic payload bit is sufficient for this bitwise array datapath.
// Addresses, bank geometry, operation enables and latency remain production.
module memory_tx_store_formal #(
    parameter int PROFILE = 1,
    parameter int MEM_RD_LATENCY = 1,
    localparam int CELLS = PROFILE == 1 ? 16 : 1024,
    localparam int ADDR_W = $clog2(CELLS),
    localparam type address_t = logic [ADDR_W-1:0]
)(
    input logic clk, reset_n,
    input logic read_enable, write_enable, write_data,
    input address_t read_address, write_address, tracked_address
);
    typedef struct packed {
        logic enable;
        address_t address;
    } read_t;
    typedef struct packed {
        logic enable;
        address_t address;
        logic data;
    } write_t;

    read_t read_pins;
    write_t write_pins;
    logic actual, stored, known = 0, sampled = 0;
    logic [MEM_RD_LATENCY-1:0] due = '0, wanted;
    assign read_pins = '{reset_n && read_enable, read_address};
    assign write_pins = '{reset_n && write_enable, write_address, write_data};

    if (MEM_RD_LATENCY == 1) begin : g_flat
        tm_payload_flat #(.N_CELL(CELLS), .CELL_W(1),
            .payload_read_t(read_t), .payload_write_t(write_t)) dut (
            .clk, .read_command(read_pins), .write_command(write_pins), .read_data(actual)
        );
        always @(posedge clk) if (known)
            a_tracked_cell: assert (dut.cells[tracked_address] == stored);
    end else begin : g_banked
        tm_payload_banked #(.N_CELL(CELLS), .CELL_W(1),
            .payload_read_t(read_t), .payload_write_t(write_t)) dut (
            .clk, .read_command(read_pins), .write_command(write_pins), .read_data(actual)
        );
        always @(posedge clk) if (known)
            a_tracked_cell: assert (
                (tracked_address[0] ? dut.g_bank[1].cells[tracked_address[ADDR_W-1:1]] :
                                      dut.g_bank[0].cells[tracked_address[ADDR_W-1:1]]) == stored);
    end

    always @(posedge clk) begin
        sampled <= 1;
        if (sampled) assume (tracked_address == $past(tracked_address));
        if (read_pins.enable && write_pins.enable) assume (read_address != write_address);
        if (write_pins.enable && write_address == tracked_address) begin
            known <= 1;
            stored <= write_data;
        end
        due[0] <= known && read_pins.enable && read_address == tracked_address;
        wanted[0] <= stored;
        for (int index = 1; index < MEM_RD_LATENCY; index++) begin
            due[index] <= due[index-1];
            wanted[index] <= wanted[index-1];
        end
        a_due_data: assert (!due[MEM_RD_LATENCY-1] || actual == wanted[MEM_RD_LATENCY-1]);
        c_distinct_commands: cover (known && read_pins.enable && read_address == tracked_address &&
                                   write_pins.enable && read_address != write_address);
        c_retained_reset: cover (known && due[MEM_RD_LATENCY-1] && !reset_n);
    end
endmodule
