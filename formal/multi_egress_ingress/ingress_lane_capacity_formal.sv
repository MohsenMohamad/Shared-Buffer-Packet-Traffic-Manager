module ingress_lane_capacity_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_ingress_types.svh"
)(input logic clk, rst_n);
    import tm_multi_fixed::*;
    localparam int FULL_BEATS = RX_STAGING_CELLS * CELL_W / DATA_W;
    localparam int FRAME_BYTES = (FULL_BEATS + 2) * DATA_W / 8;
    localparam int BEAT_COUNT_WIDTH = $clog2(FULL_BEATS + 2);
    logic [1:0] startup = 0;
    logic [BEAT_COUNT_WIDTH-1:0] sent;
    logic ready;
    ingress_t source;
    header_candidate_t candidate;
    admission_decision_t decision;
    abort_context_t cleanup;
    wire body_waiting_at_capacity = int'(lane.stage_used) == RX_STAGING_CELLS && lane.capture_count_q != 0 &&
        !lane.service_first_q && !lane.drain_q && lane.word_q == 0;

    // This is the frozen sealed-stage component boundary. The caller holds
    // writes to fill the actual lane, without modifying any internal state.
    // It does not represent the composed write arbiter's service cadence.
    tm_ingress_lane #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) lane (
        .clk, .rst_n, .active(rst_n), .ingress(source), .ingress_ready(ready), .disposition(),
        .candidate, .decision, .grant_desc('0), .staged_ready(), .staged_payload(),
        .write_take(1'b0), .write_id('0), .link_needed(), .link_predecessor(),
        .final_write(), .final_slot(), .publish_done(1'b0), .publish_slot('0), .cleanup_q(cleanup),
        .cleanup_take(cleanup.pending), .cleanup_done(cleanup.pending), .cleanup_next('0), .idle(),
        .capture_push(), .capture_class()
    );

    always_comb begin
        source = '0;
        if (rst_n && int'(sent) <= FULL_BEATS) begin
            source.valid = 1;
            source.metadata.length = 16'(FRAME_BYTES);
            source.beat.keep = '1;
            source.beat.last = MEM_RD_LATENCY == 1 && int'(sent) == FULL_BEATS;
        end
        decision = '0;
        decision.present = candidate.eligible;
        decision.result = RX_GRANT;
        decision.requested = cell_count_t'((FRAME_BYTES + 63) / 64);
    end

    always @(posedge clk) begin
        if (startup != 2)
            startup <= startup + 1'b1;
        assume (rst_n == (startup == 2));
        if (rst_n) begin
            a_full_stage_still_discards_malformed_beat: assert (!body_waiting_at_capacity ||
                !lane.head.beat.last || (lane.service_pop && lane.service_discard));
            if (MEM_RD_LATENCY == 1)
                c_full_stage_bad_format: cover (body_waiting_at_capacity && lane.head.beat.last);
            else
                c_full_stage_holds_well_formed_beat: cover (body_waiting_at_capacity &&
                    !lane.head.beat.last && !lane.service_pop);
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            sent <= '0;
        else if (source.valid && ready)
            sent <= sent + 1'b1;
    end
endmodule
