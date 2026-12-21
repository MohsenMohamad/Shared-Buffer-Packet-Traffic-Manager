// Exercise the lane's suffix update with controlled local write grants.
module tm_ingress_staging_probe #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_ingress_types.svh"
) (
    input logic clk, rst_n, active,
    output bit complete
);
    import tm_multi_fixed::*;

    ingress_t ingress;
    disposition_t disposition;
    header_candidate_t candidate;
    admission_decision_t decision;
    abort_context_t cleanup_q;
    queue_publication_t final_write;
    status_slot_t final_slot, publish_slot;
    logic ingress_ready, staged_ready, grant_write, idle, publish_done;
    desc_id_t grant_desc;
    cell_id_t write_id;
    int unsigned commits;

    assign decision = '{present: candidate.eligible && candidate.stage_room,
        result: RX_GRANT, reason: COMMITTED, requested: candidate.metadata.length == 16'd192 ? cell_count_t'(3) :
            cell_count_t'(1), default: '0};

    tm_ingress_lane #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) lane (
        .clk, .rst_n, .active, .ingress, .ingress_ready, .disposition, .candidate, .decision,
        .grant_desc, .staged_ready, .staged_payload(), .write_take(grant_write && staged_ready), .write_id,
        .link_needed(), .link_predecessor(), .final_write, .final_slot, .publish_done,
        .publish_slot, .cleanup_q, .cleanup_take(cleanup_q.pending),
        .cleanup_done(cleanup_q.pending), .cleanup_next('0), .idle, .capture_push(), .capture_class()
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            publish_done <= 1'b0;
            publish_slot <= '0;
            grant_desc <= '0;
            write_id <= '0;
            commits <= 0;
        end else if (active) begin
            publish_done <= final_write.present;
            if (final_write.present) publish_slot <= final_slot;
            if (decision.present) grant_desc <= grant_desc + desc_id_t'(1);
            if (grant_write && staged_ready) write_id <= write_id + cell_id_t'(1);
            if (disposition.valid && disposition.code == COMMITTED) commits <= commits + 1;
        end
    end

    task automatic send_beat(input int bytes, input int beat, input bit last);
        @(negedge clk);
        ingress = '{valid: 1'b1, metadata: '{length: 16'(bytes), default: '0},
            beat: '{data: 64'(beat), keep: 8'hff, last: last}};
        @(posedge clk);
        assert (ingress_ready) else $fatal(1, "staging probe capture blocked");
    endtask

    task automatic abort_two_closed(input bit accept_prefix);
        // Two full cells of a three-cell request, then an early full TLAST.
        for (int beat = 0; beat <= 16; beat++) send_beat(192, beat, beat == 16);
        @(negedge clk);
        ingress = '0;
        grant_write = accept_prefix;
        @(posedge clk);
        assert (lane.abort_mark && staged_ready && lane.closed_q == 3'd2 &&
            lane.receiving_closed_q == 3'd2 && lane.aborted_unwritten == (accept_prefix ? 3'd1 : 3'd2))
            else $fatal(1, "suffix probe did not invalidate the expected unwritten entries");
        @(negedge clk);
        grant_write = 1'b0;
        @(posedge clk);
        assert (cleanup_q.pending && cleanup_q.remaining == cell_count_t'(accept_prefix) &&
            !staged_ready) else $fatal(1, "suffix probe cleanup prefix");
        @(posedge clk);
        assert (disposition.valid && disposition.code == FRAME_ERROR)
            else $fatal(1, "suffix probe disposition");
        @(posedge clk);
        assert (idle && !disposition.valid) else $fatal(1, "suffix probe drain");
        $display("INGRESS_STAGING_EVENT suffix_abort accepted=%0b discarded=%0d",
            accept_prefix, accept_prefix ? 1 : 2);
    endtask

    task automatic full_exchange();
        for (int frame = 0; frame < RX_STAGING_CELLS; frame++) begin
            for (int beat = 0; beat < 8; beat++) send_beat(64, beat, beat == 7);
        end
        send_beat(64, 0, 1'b0);
        @(negedge clk);
        ingress = '0;
        @(posedge clk);
        assert (lane.closed_q == 3'(RX_STAGING_CELLS) &&
            lane.stage_head_q == lane.stage_tail_q && !lane.service_pop)
            else $fatal(1, "full ring failed to hold a new cell");
        @(negedge clk);
        grant_write = 1'b1;
        @(posedge clk);
        assert (lane.assembly_write && !lane.assembly_close && lane.word_q == '0)
            else $fatal(1, "full ring failed to exchange for a partial cell");
        #1;
        assert (lane.closed_q == 3'(RX_STAGING_CELLS-1) && lane.stage_used == 3'(RX_STAGING_CELLS))
            else $fatal(1, "full exchange settled occupancy");
        grant_write = 1'b0;
        for (int beat = 1; beat < 8; beat++) send_beat(64, beat, beat == 7);
        @(negedge clk);
        ingress = '0;
        grant_write = 1'b1;
        @(posedge clk);
        assert (lane.assembly_close && lane.write_take && lane.stage_used == 3'(RX_STAGING_CELLS))
            else $fatal(1, "full ring failed to close during an older write");
        repeat (8) @(negedge clk);
        assert (idle && commits == RX_STAGING_CELLS+1) else $fatal(1, "full exchange disposition drain");
        $display("INGRESS_STAGING_EVENT full_exchange commits=%0d", commits);
    endtask

    initial begin
        ingress = '0;
        grant_write = 1'b0;
        wait (active);
        abort_two_closed(1'b0);
        abort_two_closed(1'b1);
        full_exchange();
        complete = 1'b1;
    end
endmodule
