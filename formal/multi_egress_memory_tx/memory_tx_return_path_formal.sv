// Legal scheduler and RAM caller for a 60-byte one-cell frame on lane 0.
// The assertion observes the return module through the real controller.
module memory_tx_return_path_formal #(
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
    input logic clk, rst_n, ready
);
    import tm_scheduler_pkg::*;
    localparam int VISIBLE = 3 + MEM_RD_LATENCY;
    localparam cell_id_t ADDRESS = cell_id_t'(N_CELL-1);
    localparam desc_id_t DESC = desc_id_t'(1);
    localparam queue_binding_t OWNER = '{1'b1, '0, DESC,
        '{'0, 16'h9ae1, ADDRESS, cell_count_t'(1), 16'd60, 2'd1, 1'b0}};

    logic [1:0] started = '0;
    logic [2:0] phase;
    logic [3:0] accepted;
    logic eligible, take_beat, take_final, active;
    queue_binding_t [N_TX-1:0] binding, active_owner;
    logic [N_TX-1:0][FRAME_SLOTS-1:0] frame_write;
    beat_count_t [N_TX-1:0] remaining;
    egress_t [N_TX-1:0] offer;
    tx_accept_t [N_TX-1:0] feedback;
    logic [N_TX-1:0] tx_present, tx_final;
    cell_id_t [N_TX-1:0] tx_cell;
    qid_t [N_TX-1:0] tx_qid;
    desc_id_t [N_TX-1:0] tx_desc;

    always @(posedge clk) begin
        if (started < 2) begin
            assume (!rst_n);
            started <= started + 1'b1;
        end
    end
    assign active = rst_n && phase >= 2 && accepted < 8;
    assign eligible = active && phase >= 3'(VISIBLE);
    assign take_beat = eligible && ready;
    assign take_final = take_beat && accepted == 7;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= 0;
            accepted <= 0;
        end else begin
            if (phase < 3'(VISIBLE)) phase <= phase + 1'b1;
            if (take_beat) accepted <= accepted + 1'b1;
        end
    end
    always_comb begin
        binding = '0;
        active_owner = '0;
        remaining = '0;
        frame_write = '0;
        if (rst_n && phase == 1) begin
            binding[0] = OWNER;
            frame_write[0][0] = 1;
        end
        if (active) begin
            active_owner[0] = OWNER;
            remaining[0] = beat_count_t'(8-int'(accepted));
        end
    end

    tm_memory_tx #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .initialized(rst_n), .running(rst_n),
        .binding, .active_owner, .next_owner('0), .active_index('0),
        .binding_write(frame_write), .remaining, .egress_ready(N_TX'(ready)),
        .egress(offer), .accept(feedback), .committed_write('0), .committed_append('0),
        .cleanup_lookup('0), .ram_read(), .ram_write(), .ram_data('0),
        .link_append(), .tx_lookup(), .abort_lookup(), .tx_next('0), .issue(), .capture(),
        .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc
    );

    always @(posedge clk) if (started == 2) begin
        a_presentation: assert (offer[0].valid == eligible);
        a_feedback: assert (feedback[0].beat == take_beat && feedback[0].frame_final == take_final);
        a_return: assert (tx_present == N_TX'(take_final) && tx_final == N_TX'(take_final) &&
            (!take_final || (tx_cell[0] == ADDRESS && tx_desc[0] == DESC && tx_qid[0] == '0)));
        c_held_frame_final: cover (eligible && accepted == 7 && !ready &&
                                  offer[0].valid && offer[0].beat.last);
        c_accepted_frame_final: cover (take_final);
    end
endmodule
