module tm_scheduler_only_timing #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
) (
    input logic clk, rst_n, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input tm_scheduler_pkg::tx_accept_t [N_TX-1:0] tx_accept,
    input logic append_present,
    input qid_t append_qid,
    input queue_head_t [N_Q-1:0] head,
    input desc_count_t [N_Q-1:0] depth,
    output tm_queue_pkg::selection_t [N_TX-1:0] select_head,
    output queue_binding_t [N_TX-1:0] active_owner, next_owner
);
    queue_binding_t [N_TX-1:0] binding;
    logic [N_Q-1:0] active;

    for (genvar q = 0; q < N_Q; q++) begin : g_head
        assign active[q] = head[q].present;
    end
    // Wire the select lanes to the corresponding external old head using
    // the queue ABI's combinational commit rule.
    for (genvar e = 0; e < N_TX; e++) begin : g_bind
        qid_t qid;
        assign qid = {tx_id_t'(e), select_head[e].traffic_class};
        assign binding[e] = '{
            present: select_head[e].present && head[qid].present,
            qid: qid, desc: head[qid].desc, metadata: head[qid].metadata
        };
    end

    tm_scheduler_core #(.PROFILE(PROFILE)) scheduler (
        .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept,
        .append_present, .append_qid, .head, .active, .depth, .binding, .select_head,
        .active_owner, .next_owner, .running(), .bind_window(), .cursor(), .visit_open(),
        .deficit(), .queue_balance(), .port_balance(), .slot_control(), .slot_capture(),
        .slots(), .active_index(), .remaining()
    );
endmodule
