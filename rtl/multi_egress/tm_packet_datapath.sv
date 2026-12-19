// Production packet datapath with the untagged RAM boundary available for
// macro substitution. The local reset and validated policy are caller owned.
module tm_packet_datapath #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
    ,
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_ingress_types.svh"
) (
    input logic clk, rst_n, run_enable, dynamic_policy,
    input tm_multi_fixed::ingress_t [N_RX-1:0] ingress,
    output logic [N_RX-1:0] ingress_ready,
    output tm_multi_fixed::disposition_t [N_RX-1:0] disposition,
    input admission_policy_t [N_Q-1:0] policy,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input logic [N_TX-1:0] egress_ready,
    output egress_t [N_TX-1:0] egress,
    output logic initialized, running, idle,
    output cell_count_t free_cells, unreserved, reserved_free,
    output desc_count_t free_desc,
    output cell_count_t [N_Q-1:0] held,
    output logic [N_RX-1:0] capture_push,
    output logic [N_RX-1:0][7:0] capture_class,
    output admission_decision_t [N_RX-1:0] decision,
    output queue_publication_t publication,
    output payload_read_t ram_read,
    output payload_write_t ram_write,
    input cell_payload_t ram_data
);
`include "tm_multi_validate.svh"

    // Keep the actual commit and lookup feedback for mapped-path reporting.
    (* keep *) logic [N_RX-1:0] reserve_commit;
    logic [N_RX-1:0] rank_valid;
    cell_count_t [N_RX-1:0] reserve_cells;
    qid_t [N_RX-1:0] reserve_qid;
    desc_id_t [N_RX-1:0] rank_id, grant_desc;
    logic write_offer, write_accept, rx_idle;
    cell_id_t write_id;
    payload_write_t committed_write;
    cell_append_t committed_append;

    cell_lookup_t cleanup_lookup;
    (* keep *) cell_id_t cleanup_next;
    cell_id_t cleanup_cell;
    logic cleanup_present, cleanup_has_cell, cleanup_done;
    qid_t cleanup_qid;
    desc_id_t cleanup_desc;
    cell_count_t cleanup_released;

    cell_count_t pool_free, pool_unreserved, pool_reserved_free;
    desc_count_t pool_free_desc;
    cell_count_t [N_Q-1:0] pool_held;

    assign free_cells = initialized ? pool_free : '0;
    assign unreserved = initialized ? pool_unreserved : '0;
    assign reserved_free = initialized ? pool_reserved_free : '0;
    assign free_desc = initialized ? pool_free_desc : '0;
    assign held = initialized ? pool_held : '0;
    // Every queued, bound or prefetched frame still owns reservation credit.
    assign idle = initialized && rx_idle &&
        pool_unreserved == cell_count_t'(N_CELL) && pool_free_desc == desc_count_t'(N_DESC);

    tm_ingress #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) rx (
        .clk, .rst_n, .initialized, .running, .dynamic_policy, .ingress, .ingress_ready,
        .disposition, .policy, .free_cells, .unreserved, .reserved_free, .free_desc, .held,
        .rank_valid, .rank_id, .grant_desc, .reserve_commit, .reserve_cells, .reserve_qid,
        .write_offer, .write_accept, .write_id, .committed_write, .committed_append, .publication,
        .cleanup_lookup, .cleanup_next, .cleanup_present, .cleanup_has_cell, .cleanup_done,
        .cleanup_cell, .cleanup_qid, .cleanup_desc, .cleanup_released, .idle(rx_idle),
        .capture_push, .capture_class, .decision
    );

    tm_memory_tx_pooled #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) pooled (
        .clk, .rst_n, .run_enable, .queue_config, .port_config, .publication, .egress_ready,
        .egress, .reserve_commit, .reserve_cells, .reserve_qid, .rank_valid, .rank_id,
        .grant_desc, .write_offer, .write_accept, .write_id, .committed_write, .committed_append,
        .cleanup_lookup, .cleanup_next, .cleanup_present, .cleanup_has_cell, .cleanup_done,
        .cleanup_cell, .cleanup_qid, .cleanup_desc, .cleanup_released, .initialized, .running,
        .free_cells(pool_free), .unreserved(pool_unreserved), .reserved_free(pool_reserved_free),
        .free_desc(pool_free_desc), .held(pool_held), .ram_read, .ram_write, .ram_data
    );
endmodule
