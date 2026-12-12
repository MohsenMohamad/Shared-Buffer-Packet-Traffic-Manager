// Pool, queue and TX composition. The caller still owns admission, RX,
// cleanup, RUN validation and local reset release.
module tm_memory_tx_pooled #(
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
    input logic clk, rst_n, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input queue_publication_t publication,
    input logic [N_TX-1:0] egress_ready,
    output egress_t [N_TX-1:0] egress,

    input logic [N_RX-1:0] reserve_commit,
    input cell_count_t [N_RX-1:0] reserve_cells,
    input qid_t [N_RX-1:0] reserve_qid,
    output logic [N_RX-1:0] rank_valid,
    output desc_id_t [N_RX-1:0] rank_id, grant_desc,
    input logic write_offer,
    output logic write_accept,
    output cell_id_t write_id,
    input payload_write_t committed_write,
    input cell_append_t committed_append,

    input cell_lookup_t cleanup_lookup,
    output cell_id_t cleanup_next,
    input logic cleanup_present, cleanup_has_cell, cleanup_done,
    input cell_id_t cleanup_cell,
    input qid_t cleanup_qid,
    input desc_id_t cleanup_desc,
    input cell_count_t cleanup_released,

    output logic initialized, running,
    output cell_count_t free_cells, unreserved, reserved_free,
    output desc_count_t free_desc,
    output cell_count_t [N_Q-1:0] held,
    output payload_read_t ram_read,
    output payload_write_t ram_write,
    input cell_payload_t ram_data
);
`include "tm_multi_validate.svh"

    logic [N_TX-1:0] tx_present, tx_final;
    cell_id_t [N_TX-1:0] tx_cell;
    qid_t [N_TX-1:0] tx_qid;
    desc_id_t [N_TX-1:0] tx_desc;

    // Observe committed memory/TX actions at the shared system instance.
    /* verilator lint_off PINCONNECTEMPTY */
    tm_memory_tx_system #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) system (
        .clk, .rst_n, .initialized, .run_enable, .queue_config, .port_config, .publication,
        .egress_ready, .egress, .committed_write, .committed_append, .cleanup_lookup,
        .cleanup_next, .ram_read, .ram_write, .ram_data, .running, .binding(), .active_owner(),
        .next_owner(), .remaining(), .accept(), .issue(), .capture(), .link_append(),
        .tx_lookup(), .abort_lookup(), .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc
    );
    /* verilator lint_on PINCONNECTEMPTY */

    tm_resource_pools #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) pools (
        .clk, .rst_n, .reserve_commit, .reserve_cells, .reserve_qid, .rank_valid, .rank_id,
        .grant_desc, .write_offer, .write_accept, .write_id,
        .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc,
        .cleanup_present, .cleanup_has_cell, .cleanup_done, .cleanup_cell, .cleanup_qid,
        .cleanup_desc, .cleanup_released, .ready(initialized), .free_cells, .unreserved,
        .reserved_free, .free_desc, .held
    );
endmodule
