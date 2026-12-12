module tm_read_arbiter #(
    parameter int N_TX = 4,
    parameter type tx_id_t = logic [$clog2(N_TX)-1:0]
) (
    input logic clk, rst_n,
    input logic [N_TX-1:0] eligible,
    output logic [N_TX-1:0] grant
);
    tx_id_t cursor;

    // A fixed priority encoder for each starting point keeps the cyclic
    // search out of the address and next-link feedback path.
    logic [N_TX-1:0] by_cursor [N_TX];
    for (genvar start = 0; start < N_TX; start++) begin : g_cursor
        always_comb begin
            by_cursor[start] = '0;
            for (int rank = N_TX-1; rank >= 0; rank--) begin
                if (eligible[(start + rank) % N_TX])
                    by_cursor[start] = N_TX'(1) << ((start + rank) % N_TX);
            end
        end
    end

    assign grant = by_cursor[cursor];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cursor <= '0;
        else begin
            for (int lane = 0; lane < N_TX; lane++) begin
                if (grant[lane])
                    cursor <= tx_id_t'((lane + 1) % N_TX);
            end
        end
    end
endmodule
