// Queue-independent scheduler and frame storage. Only old queue views feed
// selection; committed queue events feed state updates.
module tm_scheduler_core #(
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
    input logic clk, rst_n, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input tm_scheduler_pkg::tx_accept_t [N_TX-1:0] tx_accept,
    input logic append_present,
    input qid_t append_qid,
    input queue_head_t [N_Q-1:0] head,
    input logic [N_Q-1:0] active,
    input desc_count_t [N_Q-1:0] depth,
    input queue_binding_t [N_TX-1:0] binding,
    output tm_queue_pkg::selection_t [N_TX-1:0] select_head,
    output logic running,
    output logic [N_TX-1:0] bind_window,
    output class_id_t [N_TX-1:0] cursor,
    output logic [N_Q-1:0] visit_open,
    output deficit_t [N_Q-1:0] deficit,
    output tm_scheduler_pkg::balance_t [N_Q-1:0] queue_balance,
    output tm_scheduler_pkg::balance_t [N_TX-1:0] port_balance,
    output tm_scheduler_pkg::slot_control_t [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] slot_control,
    output queue_binding_t [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] slot_capture, slots,
    output tm_scheduler_pkg::slot_index_t [N_TX-1:0] active_index,
    output queue_binding_t [N_TX-1:0] active_owner, next_owner,
    output beat_count_t [N_TX-1:0] remaining
);
`include "tm_multi_validate.svh"

    import tm_scheduler_pkg::*;
    logic start;
    logic run_state;

    assign running = rst_n && run_state;
    assign start = rst_n && run_enable && !run_state;

    // The caller presents a validated next RUN value. Fill balances on
    // the commit edge so the first running edge sees pre-edge full buckets.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            run_state <= 1'b0;
        else
            run_state <= run_enable;
    end

    for (genvar egress = 0; egress < N_TX; egress++) begin : g_egress
        localparam int FIRST = egress * N_CLASS;
        logic [N_CLASS-1:0] eligible, fits_deficit;
        frame_length_t [N_CLASS-1:0] head_length;
        quantum_t [N_CLASS-1:0] quantum;
        class_id_t examined, dispatched_class;
        logic drr_attempt, drained;

        for (genvar cls = 0; cls < N_CLASS; cls++) begin : g_class
            localparam int Q = FIRST + cls;
            logic dispatched_here;
            assign head_length[cls] = head[Q].metadata.length;
            assign quantum[cls] = queue_config[Q].quantum;
            assign eligible[cls] = active[Q] && head[Q].present &&
                (!queue_config[Q].bucket.enabled ||
                 head_length[cls] <= queue_balance[Q][31:16]) &&
                (!port_config[egress].bucket.enabled ||
                 head_length[cls] <= port_balance[egress][31:16]);
            assign dispatched_here = binding[egress].present && dispatched_class == class_id_t'(cls);

            tm_token_bucket queue_bucket (
                .clk, .rst_n, .running, .start, .config_value(queue_config[Q].bucket),
                .charge(dispatched_here), .length(head_length[cls]), .balance(queue_balance[Q])
            );
        end

        tm_class_select #(.N_CLASS(N_CLASS), .class_id_t(class_id_t)) selection (
            .window(bind_window[egress]), .mode(port_config[egress].mode),
            .strict_class(port_config[egress].strict_class), .cursor(cursor[egress]),
            .eligible, .fits_deficit, .select_head(select_head[egress]), .drr_attempt, .examined
        );

        // A singleton is empty only when its old head pops without a same-edge append.
        assign dispatched_class = class_id_t'(binding[egress].qid);
        assign drained = binding[egress].present &&
            depth[FIRST + int'(dispatched_class)] == desc_count_t'(1) &&
            !(append_present && append_qid == binding[egress].qid);

        tm_drr_state #(.N_CLASS(N_CLASS), .class_id_t(class_id_t), .deficit_t(deficit_t)) visits (
            .clk, .rst_n, .window(bind_window[egress]), .mode(port_config[egress].mode),
            .strict_class(port_config[egress].strict_class), .eligible, .quantum, .head_length,
            .attempt(drr_attempt), .examined, .dispatch(binding[egress].present), .drained,
            .dispatched_class, .fits_deficit, .cursor(cursor[egress]),
            .visit_open(visit_open[FIRST+:N_CLASS]), .deficit(deficit[FIRST+:N_CLASS])
        );

        tm_token_bucket port_bucket (
            .clk, .rst_n, .running, .start, .config_value(port_config[egress].bucket),
            .charge(binding[egress].present), .length(binding[egress].metadata.length),
            .balance(port_balance[egress])
        );

        tm_frame_slots #(
            .DATA_W(DATA_W), .MAX_FRAME_BYTES(MAX_FRAME_BYTES), .binding_t(queue_binding_t)
        ) frames (
            .clk, .rst_n, .running, .accept(tx_accept[egress]), .binding(binding[egress]),
            .window(bind_window[egress]), .slot_control(slot_control[egress]),
            .slot_capture(slot_capture[egress]), .slots(slots[egress]), .active_index(active_index[egress]),
            .active_owner(active_owner[egress]), .next_owner(next_owner[egress]), .remaining(remaining[egress])
        );
    end
endmodule
