module scheduler_ownership_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
) (
    input logic clk, rst_n, running,
    input logic [N_TX-1:0] sink,
    input queue_publication_t published,
    input queue_binding_t [N_TX-1:0] binding,
    input desc_id_t descriptor
);
    import tm_scheduler_pkg::*;
    logic sampled = 1'b0;
    logic in_queue = 1'b0;
    logic owned = 1'b0;
    tx_id_t queue_lane;
    logic [N_TX-1:0] popped, retired;
    logic [N_TX-1:0][FRAME_SLOTS-1:0] in_bank;
    logic append;

    assign append = published.present && published.desc == descriptor;

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        tx_accept_t accept;
        logic window;
        queue_binding_t [FRAME_SLOTS-1:0] slots;
        queue_binding_t first;
        beat_count_t remaining;

        assign accept.beat = rst_n && running && first.present && sink[lane];
        assign accept.frame_final = accept.beat && remaining == 1;
        assign popped[lane] = binding[lane].present && binding[lane].desc == descriptor;
        assign retired[lane] = accept.frame_final && first.desc == descriptor;

        tm_frame_slots #(.DATA_W(DATA_W), .MAX_FRAME_BYTES(MAX_FRAME_BYTES),
                         .binding_t(queue_binding_t)) dut (
            .clk, .rst_n, .running, .accept, .binding(binding[lane]), .window,
            .slot_control(), .slot_capture(), .slots,
            .active_index(), .active_owner(first), .next_owner(), .remaining
        );

        for (genvar bank = 0; bank < FRAME_SLOTS; bank++) begin : g_bank
            assign in_bank[lane][bank] = slots[bank].present && slots[bank].desc == descriptor;
        end

        always @(posedge clk) begin
            if (binding[lane].present) begin
                // The scheduler charge/selection proof discharges window
                // and length. FP-QUEUE discharges old descriptor and route.
                assume (window);
                assume (binding[lane].metadata.length inside {[16'd60:16'(MAX_FRAME_BYTES)]});
            end
            if (popped[lane])
                assume (in_queue && queue_lane == tx_id_t'(lane));
        end
    end

    always @(posedge clk) begin
        sampled <= 1'b1;
        if (!sampled) assume (!rst_n);
        if (sampled) assume ($stable(descriptor));
        if (!rst_n) begin
            in_queue <= 1'b0;
            owned <= 1'b0;
            assume (!published.present);
        end else begin
            // A publication transfers a descriptor that was free of the
            // queued and TX-owned sets at the start of this edge.
            if (append) assume (!owned);
            a_unique: assert (int'(in_queue) + $countones(in_bank) == int'(owned));
            a_one_retirement: assert ($onehot0(retired));
            a_retiring_owner: assert (!(|retired) || owned);

            if (append) begin
                in_queue <= 1'b1;
                owned <= 1'b1;
                queue_lane <= tx_id_t'(int'(published.qid) / N_CLASS);
            end
            if (|popped) in_queue <= 1'b0;
            if (|retired) owned <= 1'b0;
        end
    end
endmodule
