// A descriptor ID can belong to any egress. Each bank spans the ID space.
module tm_queue_links #(
    parameter int N_TX = 4, N_DESC = 256,
    parameter type desc_id_t = logic,
    parameter type tx_id_t = logic
) (
    input  logic clk, write_link,
    input  tx_id_t write_egress,
    input  desc_id_t write_tail, write_successor,
    input  desc_id_t [N_TX-1:0] lookup_head,
    output desc_id_t [N_TX-1:0] successor
);
    for (genvar egress = 0; egress < N_TX; egress++) begin : g_bank
        desc_id_t next_link [N_DESC];

        always_ff @(posedge clk) begin
            if (write_link && write_egress == tx_id_t'(egress))
                next_link[write_tail] <= write_successor;
        end

        assign successor[egress] = next_link[lookup_head[egress]];
    end
endmodule
