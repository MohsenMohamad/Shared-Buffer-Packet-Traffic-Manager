// One metadata read per egress refills the selected class on the pop edge.
module tm_queue_head_cache #(
    parameter int N_TX = 4, N_CLASS = 4, N_DESC = 256,
    parameter type desc_id_t = logic,
    parameter type metadata_t = logic,
    localparam int N_Q = N_TX * N_CLASS
) (
    input  logic clk, publish,
    input  desc_id_t publication_desc,
    input  metadata_t publication_metadata,
    input  desc_id_t [N_TX-1:0] successor,
    input  logic [N_Q-1:0] take_publication, follow_successor,
    output metadata_t [N_Q-1:0] cached
);
    metadata_t metadata [N_DESC];
    metadata_t [N_TX-1:0] refill_metadata;

    always_ff @(posedge clk) begin
        if (publish)
            metadata[publication_desc] <= publication_metadata;
    end

    for (genvar egress = 0; egress < N_TX; egress++) begin : g_read
        assign refill_metadata[egress] = metadata[successor[egress]];
    end

    for (genvar queue_id = 0; queue_id < N_Q; queue_id++) begin : g_cache
        always_ff @(posedge clk) begin
            if (take_publication[queue_id])
                cached[queue_id] <= publication_metadata;
            else if (follow_successor[queue_id])
                cached[queue_id] <= refill_metadata[queue_id / N_CLASS];
        end
    end
endmodule
