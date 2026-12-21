module ingress_pool_delta_check #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n, ready, write_accept,
    input logic [N_RX-1:0] reserve_commit,
    input cell_count_t [N_RX-1:0] reserve_cells,
    input qid_t [N_RX-1:0] reserve_qid,
    input logic [N_TX-1:0] tx_present,
    input qid_t [N_TX-1:0] tx_qid,
    input logic cleanup_present, cleanup_has_cell, cleanup_done,
    input qid_t cleanup_qid,
    input cell_count_t cleanup_released, free_cells, unreserved,
    input cell_count_t [N_Q-1:0] held
);
    logic history = 0;
    cell_count_t expected_free, expected_unreserved;
    cell_count_t [N_Q-1:0] expected_held;

    // The storage-width transition holds for arbitrary encoded inputs.
    // Range and ownership of the caller's transactions are separate claims.
    always @(posedge clk) begin : count_operations
        cell_count_t [N_Q-1:0] next_held;
        cell_count_t next_unreserved;
        next_held = held;
        next_unreserved = unreserved;
        for (int lane = 0; lane < N_RX; lane++)
            if (reserve_commit[lane]) begin
                next_held[reserve_qid[lane]] += reserve_cells[lane];
                next_unreserved -= reserve_cells[lane];
            end
        for (int lane = 0; lane < N_TX; lane++)
            if (tx_present[lane]) begin
                next_held[tx_qid[lane]] -= cell_count_t'(1);
                next_unreserved += cell_count_t'(1);
            end
        if (cleanup_present && cleanup_done) begin
            next_held[cleanup_qid] -= cleanup_released;
            next_unreserved += cleanup_released;
        end
        history <= 1;
        expected_held <= next_held;
        expected_unreserved <= next_unreserved;
        expected_free <= free_cells - cell_count_t'(write_accept) + cell_count_t'($countones(tx_present)) +
                         cell_count_t'(cleanup_present && cleanup_has_cell);

        if (history && rst_n && $past(rst_n && ready)) begin
            a_merged_held_update: assert (held == expected_held);
            a_merged_unreserved_update: assert (unreserved == expected_unreserved);
            a_merged_free_update: assert (free_cells == expected_free);
        end
    end
endmodule

module ingress_pool_transition_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n, write_offer,
    input logic [N_RX-1:0] reserve_commit,
    input cell_count_t [N_RX-1:0] reserve_cells,
    input qid_t [N_RX-1:0] reserve_qid,
    input logic [N_TX-1:0] tx_present, tx_final,
    input cell_id_t [N_TX-1:0] tx_cell,
    input qid_t [N_TX-1:0] tx_qid,
    input desc_id_t [N_TX-1:0] tx_desc,
    input logic cleanup_present, cleanup_has_cell, cleanup_done,
    input cell_id_t cleanup_cell,
    input qid_t cleanup_qid,
    input desc_id_t cleanup_desc,
    input cell_count_t cleanup_released
);
    logic ready, write_accept;
    cell_count_t free_cells, unreserved;
    cell_count_t [N_Q-1:0] held;
    tm_resource_pools #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .reserve_commit, .reserve_cells, .reserve_qid, .rank_valid(), .rank_id(), .grant_desc(),
        .write_offer, .write_accept, .write_id(), .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc,
        .cleanup_present, .cleanup_has_cell, .cleanup_done, .cleanup_cell, .cleanup_qid, .cleanup_desc,
        .cleanup_released, .ready, .free_cells, .unreserved, .reserved_free(), .free_desc(), .held
    );
    ingress_pool_delta_check #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) check_deltas (
        .clk, .rst_n, .ready, .write_accept, .reserve_commit, .reserve_cells, .reserve_qid, .tx_present, .tx_qid,
        .cleanup_present, .cleanup_has_cell, .cleanup_done, .cleanup_qid, .cleanup_released,
        .free_cells, .unreserved, .held
    );
    logic history = 0;
    always @(posedge clk) begin
        history <= 1;
        if (!history) assume (!rst_n);
        c_concurrent_changes: cover (rst_n && ready && write_accept && (|reserve_commit) && (|tx_present) &&
                                    cleanup_present && cleanup_done);
    end
endmodule
