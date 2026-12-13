module tm_tx_serializer #(
    parameter int DATA_W = 64,
    parameter int CELL_W = 512,
    parameter type offer_t = logic,
    parameter type metadata_t = logic,
    parameter type class_id_t = logic [1:0],
    parameter type tx_id_t = logic,
    parameter type beat_count_t = logic,
    localparam int BEAT_BYTES = DATA_W / 8,
    localparam int CELL_BEATS = CELL_W / DATA_W,
    localparam type beat_index_t = logic [$clog2(CELL_BEATS)-1:0]
) (
    input logic clk, rst_n, eligible, ready,
    input logic [CELL_W-1:0] payload,
    // The reader consumes the chain fields in the shared metadata record.
    /* verilator lint_off UNUSEDSIGNAL */
    input metadata_t metadata,
    /* verilator lint_on UNUSEDSIGNAL */
    input class_id_t traffic_class,
    input tx_id_t destination,
    input beat_count_t remaining,
    output offer_t offer,
    output tm_scheduler_pkg::tx_accept_t accept,
    output logic cell_final
);
    beat_index_t beat_index;
    logic last;
    localparam int TAIL_W = $clog2(BEAT_BYTES);

    assign last = remaining == beat_count_t'(1);
    assign offer = '{
        valid: eligible,
        beat: '{data: payload[DATA_W*beat_index+:DATA_W],
                keep: keep_mask(last, TAIL_W'(metadata.length)), last: last},
        source: metadata.source,
        destination: destination,
        traffic_class: traffic_class,
        length: metadata.length,
        tag_value: metadata.tag_value,
        original_ecn: metadata.original_ecn,
        mark_request: metadata.mark_request
    };
    assign accept.beat = eligible && ready;
    assign accept.frame_final = accept.beat && last;
    assign cell_final = accept.beat && (last || beat_index == beat_index_t'(CELL_BEATS-1));

    function automatic logic [BEAT_BYTES-1:0] keep_mask(input logic final_beat,
                                                       input logic [TAIL_W-1:0] tail);
        for (int byte_id = 0; byte_id < BEAT_BYTES; byte_id++)
            keep_mask[byte_id] = !final_beat || tail == '0 || byte_id < int'(tail);
    endfunction

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            beat_index <= '0;
        else if (accept.beat)
            beat_index <= cell_final ? '0 : beat_index + beat_index_t'(1);
    end
endmodule
