module ingress_pool_delta_check #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`include "tm_multi_types.svh"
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

    // The storage-width transition holds for arbitrary encoded inputs.
    // Range and ownership of the caller's transactions are separate claims.
    always @(posedge clk) begin : count_operations
        cell_count_t next_unreserved;
        next_unreserved = unreserved + cell_count_t'($countones(tx_present));
        for (int lane = 0; lane < N_RX; lane++)
            if (reserve_commit[lane])
                next_unreserved -= reserve_cells[lane];
        if (cleanup_present && cleanup_done)
            next_unreserved += cleanup_released;
        history <= 1;
        expected_unreserved <= next_unreserved;
        expected_free <= free_cells - cell_count_t'(write_accept) + cell_count_t'($countones(tx_present)) +
                         cell_count_t'(cleanup_present && cleanup_has_cell);

        if (history && rst_n && $past(rst_n && ready)) begin
            a_merged_unreserved_update: assert (unreserved == expected_unreserved);
            a_merged_free_update: assert (free_cells == expected_free);
        end
    end
    for (genvar queue_id = 0; queue_id < N_Q; queue_id++) begin : g_held_delta
        cell_count_t expected_held;
        always @(posedge clk) begin : count_queue_operations
            cell_count_t next_held;
            next_held = held[queue_id];
            for (int lane = 0; lane < N_RX; lane++)
                if (reserve_commit[lane] && reserve_qid[lane] == qid_t'(queue_id))
                    next_held += reserve_cells[lane];
            for (int lane = 0; lane < N_TX; lane++)
                if (tx_present[lane] && tx_qid[lane] == qid_t'(queue_id))
                    next_held -= cell_count_t'(1);
            if (cleanup_present && cleanup_done && cleanup_qid == qid_t'(queue_id))
                next_held -= cleanup_released;
            expected_held <= next_held;
            if (history && rst_n && $past(rst_n && ready))
                a_merged_held_update: assert (held[queue_id] == expected_held);
        end
    end
endmodule

module ingress_descriptor_population_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`include "tm_multi_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n, ready,
    input logic [N_RX-1:0] reserve_commit,
    input logic [N_TX:0] return_present,
    input desc_id_t [N_TX:0] return_desc
);
    logic [N_RX-1:0] rank_valid;
    desc_id_t [N_RX-1:0] rank_id;
    desc_count_t free_count;
    logic history = 0;

    tm_descriptor_pool #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .ready, .reserve_commit, .return_present, .return_desc, .rank_valid, .rank_id, .free_count
    );

    wire [N_DESC-1:0] old_free = dut.free_bits;
    always @(posedge clk) begin : pool_contract
        logic [N_DESC-1:0] selected, returned;
        history <= 1;
        selected = '0;
        returned = '0;
        if (!history)
            assume (!rst_n);
        if (history && rst_n) begin
            a_descriptor_bitmap_population: assert (free_count == desc_count_t'($countones(old_free)));
            for (int rank = 0; rank < N_RX; rank++)
                if (rank_valid[rank])
                    selected[rank_id[rank]] = 1;
            if (ready) begin
                // The composed caller must discharge these old-ownership
                // preconditions. They are independent of advertised free_count.
                assume ($countones(reserve_commit) <= $countones(old_free));
                for (int lane = 0; lane <= N_TX; lane++) begin
                    if (return_present[lane]) begin
                        assume (!old_free[return_desc[lane]] && !returned[return_desc[lane]]);
                        returned[return_desc[lane]] = 1;
                    end
                end
                a_descriptor_no_return_bypass: assert ((selected & returned) == '0);
                c_descriptor_multi_grant: cover (&reserve_commit);
                c_descriptor_concurrent_recycle: cover ((|reserve_commit) && (&return_present));
                c_descriptor_release_only: cover (!(|reserve_commit) && (|return_present));
            end
        end
    end
    for (genvar rank = 0; rank < N_RX; rank++) begin : g_rank_contract
        always @(posedge clk) if (history && rst_n) begin
            a_descriptor_rank_valid_for_bitmap: assert (rank_valid[rank] == (rank < $countones(old_free)));
            a_descriptor_rank_old_free: assert (!rank_valid[rank] || old_free[rank_id[rank]]);
        end
        for (genvar prior = 0; prior < rank; prior++) begin : g_prior
            always @(posedge clk) if (history && rst_n)
                a_descriptor_ranks_unique: assert (!rank_valid[rank] || !rank_valid[prior] ||
                                                   rank_id[prior] != rank_id[rank]);
        end
    end
endmodule

module ingress_pool_transition_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`include "tm_multi_types.svh"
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
