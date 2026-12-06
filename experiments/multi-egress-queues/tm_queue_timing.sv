// Packet RR and a binding register model the isolated TM04 consumer.
module tm_queue_timing #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
) (
    input logic clk, rst_n,
    input queue_publication_t publication,
    input logic [N_TX-1:0] bind_window,
    input logic [N_Q-1:0][15:0] queue_credit_bytes,
    input logic [N_TX-1:0][15:0] port_credit_bytes,
    output logic [N_Q-1:0] active,
    output desc_count_t [N_Q-1:0] depth,
    output queue_binding_t [N_TX-1:0] bound
);
    tm_queue_pkg::selection_t [N_TX-1:0] select_head;
    queue_binding_t [N_TX-1:0] binding;
    queue_head_t [N_Q-1:0] head;

    tm_queues #(.PROFILE(PROFILE)) dut (
        .clk, .rst_n, .publication, .select_head, .published(), .dispatched(),
        .binding, .head, .active, .depth
    );

    for (genvar egress = 0; egress < N_TX; egress++) begin : g_consumer
        logic [N_CLASS-1:0] eligible, rotated;
        class_id_t cursor, offset;

        for (genvar traffic_class = 0; traffic_class < N_CLASS; traffic_class++) begin : g_class
            localparam int QID = egress * N_CLASS + traffic_class;
            assign eligible[traffic_class] = active[QID] &&
                head[QID].metadata.length <= queue_credit_bytes[QID] &&
                head[QID].metadata.length <= port_credit_bytes[egress];
        end

        assign rotated = (eligible >> cursor) | (eligible << (N_CLASS - int'(cursor)));
        assign offset = rotated[0] ? 2'd0 : rotated[1] ? 2'd1 : rotated[2] ? 2'd2 : 2'd3;
        assign select_head[egress] = '{
            present: bind_window[egress] && (|eligible),
            traffic_class: cursor + offset
        };

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                cursor <= '0;
                bound[egress] <= '0;
            end else begin
                bound[egress].present <= binding[egress].present;
                if (binding[egress].present) begin
                    bound[egress] <= binding[egress];
                    cursor <= select_head[egress].traffic_class + class_id_t'(1);
                end
            end
        end
    end
endmodule
