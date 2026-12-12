module memory_tx_links_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
    ,
`define TM_MULTI_ANSI_TYPES
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk,
    input cell_id_t tracked_address,
    input cell_append_t append,
    input cell_lookup_t tx_lookup, abort_lookup
);
    logic sampled = 0, known = 0;
    cell_id_t stored, tx_next, abort_next;

    tm_cell_links #(.N_CELL(N_CELL), .cell_id_t(cell_id_t),
        .cell_append_t(cell_append_t), .cell_lookup_t(cell_lookup_t)) dut (
        .clk, .append, .tx_lookup, .abort_lookup, .tx_next, .abort_next
    );

    always @(posedge clk) begin
        sampled <= 1;
        if (sampled) assume (tracked_address == $past(tracked_address));
        if (known) begin
            a_tracked_link: assert (dut.successors[tracked_address] == stored);
            a_tx_lookup: assert (!tx_lookup.enable || tx_lookup.address != tracked_address || tx_next == stored);
            a_abort_lookup: assert (!abort_lookup.enable || abort_lookup.address != tracked_address ||
                                   abort_next == stored);
            c_distinct_append_lookup: cover (append.enable && append.predecessor != tracked_address &&
                tx_lookup.enable && tx_lookup.address == tracked_address && abort_lookup.enable &&
                abort_lookup.address != tracked_address && abort_lookup.address != append.predecessor);
            c_rewrite: cover (append.enable && append.predecessor == tracked_address &&
                             append.successor != stored);
        end
        if (append.enable && append.predecessor == tracked_address) begin
            known <= 1;
            stored <= append.successor;
        end
    end
endmodule
