module tm_frame_slots #(
    parameter int DATA_W = 64,
    parameter int MAX_FRAME_BYTES = 1536,
    parameter type binding_t = logic,
    localparam int BEAT_BYTES = DATA_W / 8,
    localparam int MAX_BEATS = (MAX_FRAME_BYTES + BEAT_BYTES - 1) / BEAT_BYTES,
    localparam type beat_count_t = logic [$clog2(MAX_BEATS+1)-1:0]
) (
    input logic clk, rst_n, running,
    input tm_scheduler_pkg::tx_accept_t accept,
    input binding_t binding,
    output logic window,
    output tm_scheduler_pkg::slot_control_t [tm_scheduler_pkg::FRAME_SLOTS-1:0] slot_control,
    output binding_t [tm_scheduler_pkg::FRAME_SLOTS-1:0] slot_capture, slots,
    output tm_scheduler_pkg::slot_index_t active_index,
    output binding_t active_owner, next_owner,
    output beat_count_t remaining
);
    import tm_scheduler_pkg::*;

    beat_count_t [FRAME_SLOTS-1:0] beats;
    logic take_beat, retire;
    slot_index_t destination;

    assign active_owner = slots[active_index];
    assign next_owner = slots[~active_index];
    assign remaining = beats[active_index];
    assign window = rst_n && running && !next_owner.present &&
        (!active_owner.present || remaining <= beat_count_t'(tm_multi_fixed::BIND_REMAINING_BEATS));

    assign take_beat = rst_n && running && accept.beat && active_owner.present;
    assign retire = take_beat && accept.frame_final;

    // Replace a retiring sole owner directly. A populated successor moves
    // into the active role by changing the index, without rewriting its slot.
    assign destination = !active_owner.present || retire ? active_index : ~active_index;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            active_index <= '0;
        else if (retire && next_owner.present)
            active_index <= ~active_index;
    end

    for (genvar slot = 0; slot < FRAME_SLOTS; slot++) begin : g_slot
        localparam slot_index_t INDEX = slot_index_t'(slot);
        assign slot_control[slot] = '{
            clear: retire && active_index == INDEX,
            write: binding.present && destination == INDEX,
            destination: INDEX
        };
        assign slot_capture[slot] = slot_control[slot].write ? binding : '0;

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                slots[slot] <= '0;
                beats[slot] <= '0;
            end else if (slot_control[slot].write) begin
                slots[slot] <= slot_capture[slot];
                beats[slot] <= beat_count_t'(slot_capture[slot].metadata.length / 16'(BEAT_BYTES)) +
                    beat_count_t'((slot_capture[slot].metadata.length % 16'(BEAT_BYTES)) != 16'd0);
            end else if (slot_control[slot].clear) begin
                slots[slot].present <= 1'b0;
                beats[slot] <= '0;
            end else if (take_beat && active_index == INDEX) begin
                beats[slot] <= beats[slot] - beat_count_t'(1);
            end
        end
    end
endmodule
