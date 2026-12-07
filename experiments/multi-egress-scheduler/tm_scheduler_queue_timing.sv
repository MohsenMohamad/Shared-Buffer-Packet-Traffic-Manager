module tm_scheduler_queue_timing #(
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
    input queue_publication_t publication,
    output queue_dispatch_t [N_TX-1:0] dispatched,
    output queue_binding_t [N_TX-1:0] active_owner, next_owner
);
    tm_scheduler #(.PROFILE(PROFILE)) dut (
        .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept, .publication,
        .dispatched, .active_owner, .next_owner, .published(), .head(), .active(), .depth(),
        .binding(), .select_head(), .running(), .bind_window(), .cursor(), .visit_open(),
        .deficit(), .queue_balance(), .port_balance(), .slot_control(), .slot_capture(),
        .slots(), .active_index(), .remaining()
    );
endmodule
