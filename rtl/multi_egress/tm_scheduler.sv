// Standalone production boundary for the cached queues and scheduler.
module tm_scheduler #(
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
    input queue_publication_t publication,
    output queue_publication_t published,
    output queue_head_t [N_Q-1:0] head,
    output logic [N_Q-1:0] active,
    output desc_count_t [N_Q-1:0] depth,
    output queue_dispatch_t [N_TX-1:0] dispatched,
    output queue_binding_t [N_TX-1:0] binding,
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

    queue_publication_t enabled_publication;
    always_comb begin
        enabled_publication = publication;
        enabled_publication.present = running && publication.present;
    end

    tm_queues #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) queues (
        .clk, .rst_n, .publication(enabled_publication), .select_head,
        .published, .dispatched, .binding, .head, .active, .depth
    );

    tm_scheduler_core #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) scheduler (
        .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept,
        .append_present(published.present), .append_qid(published.qid),
        .head, .active, .depth, .binding, .select_head, .running,
        .bind_window, .cursor, .visit_open, .deficit, .queue_balance, .port_balance,
        .slot_control, .slot_capture, .slots, .active_index, .active_owner, .next_owner, .remaining
    );
endmodule
