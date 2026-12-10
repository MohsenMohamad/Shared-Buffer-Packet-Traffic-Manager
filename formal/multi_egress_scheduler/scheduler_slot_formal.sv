module scheduler_slot_formal #(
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
    input queue_binding_t [N_TX-1:0] binding
);
    import tm_scheduler_pkg::*;

    logic sampled = 1'b0;
    always @(posedge clk) begin
        sampled <= 1'b1;
        if (!sampled) assume (!rst_n);
    end

    function automatic beat_count_t beats(queue_binding_t record);
        return beat_count_t'((17'(record.metadata.length) + 17'd7) / 8);
    endfunction

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        tx_accept_t accept;
        logic window;
        slot_control_t [FRAME_SLOTS-1:0] controls;
        queue_binding_t [FRAME_SLOTS-1:0] capture, slots;
        slot_index_t active_index;
        queue_binding_t active_owner, next_owner;
        beat_count_t remaining;

        queue_binding_t first = '0;
        queue_binding_t second = '0;
        beat_count_t left = '0;
        logic opportunity;
        logic final_beat;

        assign opportunity = rst_n && running && !second.present &&
                             (!first.present || left <= beat_count_t'(16));
        assign accept.beat = rst_n && running && first.present && sink[lane];
        assign final_beat = accept.beat && left == beat_count_t'(1);
        assign accept.frame_final = final_beat;

        tm_frame_slots #(.DATA_W(DATA_W), .MAX_FRAME_BYTES(MAX_FRAME_BYTES),
                         .binding_t(queue_binding_t)) dut (
            .clk, .rst_n, .running, .accept, .binding(binding[lane]), .window,
            .slot_control(controls), .slot_capture(capture), .slots,
            .active_index, .active_owner, .next_owner, .remaining
        );

        always @(posedge clk) begin
            if (!rst_n) begin
                assume (!binding[lane].present);
                first <= '0;
                second <= '0;
                left <= '0;
                assert (!window && !controls[0].write && !controls[1].write);
                a_reset_slots: assert (!active_owner.present && !next_owner.present && remaining == 0);
            end else begin
                if (binding[lane].present) begin
                    assume (opportunity);
                    assume (binding[lane].metadata.length >= 16'd60 &&
                            binding[lane].metadata.length <= 16'(MAX_FRAME_BYTES));
                end
                assert (window == opportunity);
                assert ((active_owner.present ? active_owner : '0) == first);
                assert ((next_owner.present ? next_owner : '0) == second);
                assert (remaining == left);
                assert (first.present == (left != 0));
                assert (!second.present || first.present);
                if (second.present) begin
                    assert (second.metadata.length >= 16'd60 &&
                            second.metadata.length <= 16'(MAX_FRAME_BYTES));
                    assert (dut.beats[~active_index] == beats(second));
                end else begin
                    assert (dut.beats[~active_index] == 0);
                end
                assert ((int'(controls[0].write) + int'(controls[1].write)) ==
                        int'(binding[lane].present));
                for (int bank = 0; bank < FRAME_SLOTS; bank++) begin
                    if (controls[bank].write) begin
                        assert (capture[bank] == binding[lane]);
                        assert (controls[bank].destination == slot_index_t'(bank));
                    end
                    assert (controls[bank].clear == (final_beat && active_index == slot_index_t'(bank)));
                end
                if (!first.present || final_beat) begin
                    first <= second.present ? second :
                             binding[lane].present ? binding[lane] : '0;
                    left <= second.present ? beats(second) :
                            binding[lane].present ? beats(binding[lane]) : '0;
                    second <= '0;
                end else begin
                    if (binding[lane].present) second <= binding[lane];
                    if (accept.beat) left <= left - beat_count_t'(1);
                end
            end
        end
    end
endmodule
