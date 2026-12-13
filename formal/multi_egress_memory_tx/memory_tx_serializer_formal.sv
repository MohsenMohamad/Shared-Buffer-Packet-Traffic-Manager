module memory_tx_serializer_formal #(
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
    input logic clk, rst_n, ready, begin_frame, make_cell_visible,
    input queue_metadata_t metadata_input,
    input class_id_t traffic_class_input,
    input tx_id_t destination_input,
    input cell_payload_t cell_input
);
    import tm_scheduler_pkg::*;
    logic sampled = 0, live, visible, held;
    beat_count_t total_beats, sent;
    logic [2:0] position;
    queue_metadata_t metadata;
    class_id_t traffic_class;
    tx_id_t destination;
    cell_payload_t cell_image;
    egress_t offer, previous_offer;
    tx_accept_t accept;
    logic retire_cell, last, take_beat, take_cell, eligible;
    logic [7:0] keep;
    logic [63:0] data;

    always @(posedge clk) begin
        sampled <= 1;
        if (!sampled) assume (!rst_n);
    end

    assign eligible = rst_n && live && visible;
    assign take_beat = eligible && ready;
    assign last = sent + 1'b1 == total_beats;
    assign take_cell = take_beat && (last || position == 7);
    assign data = 64'(cell_image >> (64*int'(position)));
    for (genvar byte_id = 0; byte_id < 8; byte_id++) begin : g_keep
        assign keep[byte_id] = !last || 8*int'(sent)+byte_id < int'(metadata.length);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            live <= 0;
            visible <= 0;
            held <= 0;
            sent <= 0;
            position <= 0;
        end else begin
            held <= eligible && !ready;
            if (!live && begin_frame && metadata_input.length >= 60 &&
                metadata_input.length <= 16'(MAX_FRAME_BYTES)) begin
                live <= 1;
                sent <= 0;
            end
            if (live && !visible && make_cell_visible) visible <= 1;
            if (take_beat) begin
                sent <= sent + 1'b1;
                position <= take_cell ? 3'd0 : position + 1'b1;
                if (take_cell) visible <= 0;
                if (last) live <= 0;
            end
        end
    end

    always @(posedge clk) begin
        if (rst_n && !live && begin_frame && metadata_input.length >= 60 &&
            metadata_input.length <= 16'(MAX_FRAME_BYTES)) begin
            metadata <= metadata_input;
            traffic_class <= traffic_class_input;
            destination <= destination_input;
            total_beats <= beat_count_t'((int'(metadata_input.length)+7)/8);
        end
        if (rst_n && live && !visible && make_cell_visible) cell_image <= cell_input;
        previous_offer <= offer;
    end

    tm_tx_serializer #(.DATA_W(DATA_W), .CELL_W(CELL_W), .offer_t(egress_t),
        .metadata_t(queue_metadata_t), .class_id_t(class_id_t), .tx_id_t(tx_id_t),
        .beat_count_t(beat_count_t)) dut (
        .clk, .rst_n, .eligible, .ready, .payload(cell_image), .metadata,
        .traffic_class, .destination, .remaining(total_beats-sent), .offer, .accept,
        .cell_final(retire_cell)
    );

    always @(posedge clk) if (sampled) begin
        a_idle_position: assert (live || (position == 0 && !visible));
        a_live_position: assert (!live || (sent < total_beats && position == sent[2:0]));
        a_frame_shape: assert (!live || (metadata.length >= 60 &&
            metadata.length <= 16'(MAX_FRAME_BYTES) &&
            total_beats == beat_count_t'((int'(metadata.length)+7)/8)));
        a_position: assert (dut.beat_index == position);
        a_valid: assert (offer.valid == eligible);
        a_output: assert (!eligible || offer ==
            egress_t'({1'b1, data, keep, last, metadata.source, destination, traffic_class,
                       metadata.length, metadata.tag_value, metadata.original_ecn, metadata.mark_request}));
        a_held: assert (!rst_n || !held || offer == previous_offer);
        a_feedback: assert (accept == {take_beat, take_beat && last} && retire_cell == take_cell);
        c_hold_final: cover (eligible && last && !ready);
        c_partial_final: cover (take_beat && last && keep != 8'hff);
        c_cell_turn: cover (take_cell && !last);
        c_max_length: cover (eligible && metadata.length == 16'(MAX_FRAME_BYTES));
    end
endmodule
