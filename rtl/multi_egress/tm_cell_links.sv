module tm_cell_links #(
    parameter int N_CELL = 1024,
    parameter type cell_id_t = logic [$clog2(N_CELL)-1:0],
    parameter type cell_append_t = logic,
    parameter type cell_lookup_t = logic
) (
    input logic clk,
    input cell_append_t append,
    // Enable qualifies the result for the caller. Keep it outside the address mux.
    /* verilator lint_off UNUSEDSIGNAL */
    input cell_lookup_t tx_lookup, abort_lookup,
    /* verilator lint_on UNUSEDSIGNAL */
    output cell_id_t tx_next, abort_next
);
    cell_id_t successors [N_CELL];

    always_ff @(posedge clk) begin
        if (append.enable)
            successors[append.predecessor] <= append.successor;
    end

    assign tx_next = successors[tx_lookup.address];
    assign abort_next = successors[abort_lookup.address];
endmodule
