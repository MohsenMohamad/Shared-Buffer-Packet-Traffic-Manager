// Production composition up to the replaceable RAM and the committed RX,
// admission and cleanup callers. Return vectors connect directly to the pools.
module tm_memory_tx_system #(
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
) (
    input logic clk, rst_n, initialized, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input queue_publication_t publication,
    input logic [N_TX-1:0] egress_ready,
    output egress_t [N_TX-1:0] egress,
    input payload_write_t committed_write,
    input cell_append_t committed_append,
    input cell_lookup_t cleanup_lookup,
    output cell_id_t cleanup_next,
    output payload_read_t ram_read,
    output payload_write_t ram_write,
    input cell_payload_t ram_data,
    output logic running,
    output queue_binding_t [N_TX-1:0] binding, active_owner, next_owner,
    output beat_count_t [N_TX-1:0] remaining,
    output tm_scheduler_pkg::tx_accept_t [N_TX-1:0] accept,
    output tx_issue_t issue,
    output tx_capture_t capture,
    output cell_append_t link_append,
    output cell_lookup_t tx_lookup, abort_lookup,
    output logic [N_TX-1:0] tx_present, tx_final,
    output cell_id_t [N_TX-1:0] tx_cell,
    output qid_t [N_TX-1:0] tx_qid,
    output desc_id_t [N_TX-1:0] tx_desc
);
`include "tm_multi_validate.svh"

    import tm_scheduler_pkg::*;

    slot_index_t [N_TX-1:0] active_index;
    slot_control_t [N_TX-1:0][FRAME_SLOTS-1:0] slot_control;
    logic [N_TX-1:0][FRAME_SLOTS-1:0] binding_write;
    // Retain the live link data node for the issue-edge timing check.
    (* keep *) cell_id_t tx_next;

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        for (genvar slot = 0; slot < FRAME_SLOTS; slot++) begin : g_slot
            assign binding_write[lane][slot] = slot_control[lane][slot].write;
        end
    end

    // These scheduler outputs remain available at their owning instance.
    /* verilator lint_off PINCONNECTEMPTY */
    tm_scheduler #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) scheduler (
        .clk, .rst_n, .run_enable(run_enable && initialized), .queue_config, .port_config,
        .tx_accept(accept), .publication, .published(), .head(), .active(), .depth(),
        .dispatched(), .binding, .select_head(), .running, .bind_window(), .cursor(),
        .visit_open(), .deficit(), .queue_balance(), .port_balance(), .slot_control,
        .slot_capture(), .slots(), .active_index, .active_owner, .next_owner, .remaining
    );
    /* verilator lint_on PINCONNECTEMPTY */

    tm_memory_tx #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) controller (
        .clk, .rst_n, .initialized, .running, .binding, .active_owner, .next_owner,
        .active_index, .binding_write, .remaining, .egress_ready, .egress, .accept,
        .committed_write, .committed_append, .cleanup_lookup, .ram_read, .ram_write, .ram_data,
        .link_append, .tx_lookup, .abort_lookup, .tx_next, .issue, .capture,
        .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc
    );

    tm_cell_links #(
        .N_CELL(N_CELL), .cell_id_t(cell_id_t), .cell_append_t(cell_append_t),
        .cell_lookup_t(cell_lookup_t)
    ) links (
        .clk, .append(link_append), .tx_lookup, .abort_lookup, .tx_next, .abort_next(cleanup_next)
    );
endmodule
