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
    parameter int CHECK_GROUP = 35,
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`include "tm_multi_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n, ready,
    input logic [N_RX-1:0] reserve_commit,
    input logic [N_TX:0] return_present,
    input desc_id_t [N_TX:0] return_desc,
    input desc_id_t tracked_descriptor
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
            if (CHECK_GROUP == 35)
                a_descriptor_bitmap_population: assert (free_count == desc_count_t'($countones(old_free)));
            for (int rank = 0; rank < N_RX; rank++)
                if (rank_valid[rank])
                    selected[rank_id[rank]] = 1;
            if (ready) begin
                // The composed caller must discharge these old-ownership
                // preconditions. They are independent of advertised free_count.
                if (CHECK_GROUP == 35)
                    assume ($countones(reserve_commit) <= $countones(old_free));
                for (int lane = 0; lane <= N_TX; lane++) begin
                    if (return_present[lane]) begin
                        assume (!old_free[return_desc[lane]] && !returned[return_desc[lane]]);
                        if (CHECK_GROUP == 98)
                            assume (return_desc[lane][0]);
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
            if (CHECK_GROUP == 35)
                a_descriptor_rank_valid_for_bitmap: assert (rank_valid[rank] == (rank < $countones(old_free)));
            else begin
                a_rank_availability_matches_remaining_set: assert (rank_valid[rank] == (|dut.rank_bits[rank]));
                a_rank_consumes_a_remaining_descriptor: assert (!rank_valid[rank] || dut.rank_bits[rank][rank_id[rank]]);
            end
            a_descriptor_rank_old_free: assert (!rank_valid[rank] || old_free[rank_id[rank]]);
        end
        for (genvar prior = 0; prior < rank; prior++) begin : g_prior
            always @(posedge clk) if (history && rst_n)
                a_descriptor_ranks_unique: assert (!rank_valid[rank] || !rank_valid[prior] ||
                                                   rank_id[prior] != rank_id[rank]);
        end
    end

    if (CHECK_GROUP inside {97, 98}) begin : g_partitioned_population
        logic expected_bit;
        desc_count_t expected_count;
        logic allocated, returned;

        always_comb begin
            allocated = 0;
            returned = 0;
            for (int rank = 0; rank < N_RX; rank++)
                allocated |= rank < $countones(reserve_commit) && rank_valid[rank] &&
                    rank_id[rank] == tracked_descriptor;
            for (int lane = 0; lane <= N_TX; lane++)
                returned |= return_present[lane] && return_desc[lane] == tracked_descriptor;
        end

        always @(posedge clk) begin
            if (history)
                assume ($stable(tracked_descriptor));
            if (history && rst_n) begin
                a_descriptor_symbolic_bit_transition: assert (old_free[tracked_descriptor] == expected_bit);
                a_descriptor_count_delta: assert (free_count == expected_count);
                if ($past(rst_n))
                    c_descriptor_reusable_after_return: cover (ready && allocated && $past(ready && returned));
            end
            expected_bit <= !rst_n || (ready && returned) ||
                (old_free[tracked_descriptor] && !(ready && allocated));
            expected_count <= !rst_n ? desc_count_t'(N_DESC) : free_count +
                desc_count_t'(ready ? $countones(return_present) : 0) -
                desc_count_t'(ready ? $countones(reserve_commit) : 0);
        end

        for (genvar rank = 0; rank < N_RX; rank++) begin : g_removal
            always @(posedge clk) if (history && rst_n) begin
                if (rank == 0)
                    a_rank_starts_at_old_free: assert (dut.rank_bits[rank][tracked_descriptor] == old_free[tracked_descriptor]);
                else
                    a_rank_subtracts_previous_selection: assert (dut.rank_bits[rank][tracked_descriptor] ==
                        (dut.rank_bits[rank-1][tracked_descriptor] &&
                         !(rank_valid[rank-1] && rank_id[rank-1] == tracked_descriptor)));
            end
        end
    end
endmodule

module ingress_cell_population_formal #(
    parameter int CHECK_GROUP = 58,
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`include "tm_multi_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n, ready, write_offer, reserved_available,
    input logic [N_TX:0] return_present,
    input cell_id_t [N_TX:0] return_cell,
    input cell_id_t tracked_address
);
    logic history = 0;
    logic write_accept;
    cell_id_t write_id;
    cell_count_t free_count;

    tm_cell_pool #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .ready, .write_offer, .reserved_available, .return_present, .return_cell,
        .write_accept, .write_id, .free_count
    );

    wire [N_CELL-1:0] old_free = dut.free_bits;
    always @(posedge clk) begin : pool_contract
        logic [N_CELL-1:0] returned;
        history <= 1;
        returned = '0;
        if (!history)
            assume (!rst_n);
        if (history && rst_n) begin
            // Return-lane ownership is supplied by the composed caller.
            // Allocation eligibility uses the pre-edge bitmap, even when a cell returns.
            if (ready) begin
                for (int lane = 0; lane <= N_TX; lane++) begin
                    if (return_present[lane]) begin
                        assume (!old_free[return_cell[lane]] && !returned[return_cell[lane]]);
                        if (CHECK_GROUP == 59)
                            assume (return_cell[lane][0]);
                        returned[return_cell[lane]] = 1;
                    end
                end
            end
            if (PROFILE == 1)
                a_cell_bitmap_population: assert (int'(free_count) == $countones(old_free));
            a_cell_reserved_offer_acceptance: assert (
                write_accept == (ready && write_offer && reserved_available && (|old_free)));
            a_cell_write_selects_old_free: assert (!write_accept || old_free[write_id]);
            a_cell_no_return_bypass: assert (!write_accept || !returned[write_id]);
            c_cell_allocate_and_all_returns: cover (write_accept && (&return_present));
            if (PROFILE == 1 && CHECK_GROUP == 58)
                c_cell_return_with_no_old_free: cover (ready && write_offer && reserved_available &&
                    old_free == '0 && (|return_present) && !write_accept);
            if ($past(rst_n))
                c_cell_previous_return_is_eligible: cover (write_accept && $past(ready && return_present[0]) &&
                    write_id == $past(return_cell[0]));
        end
    end

    if (PROFILE != 1) begin : g_partitioned_population
        logic expected_free_bit;
        cell_count_t expected_free_count;
        always @(posedge clk) begin
            logic returned_address;
            returned_address = 0;
            for (int lane = 0; lane <= N_TX; lane++)
                returned_address |= return_present[lane] && return_cell[lane] == tracked_address;
            if (history) assume ($stable(tracked_address));
            expected_free_bit <= !rst_n || (ready && returned_address) ||
                (old_free[tracked_address] && !(write_accept && write_id == tracked_address));
            expected_free_count <= !rst_n ? cell_count_t'(N_CELL) : free_count +
                cell_count_t'(ready ? $countones(return_present) : 0) - cell_count_t'(write_accept);
            // The disjoint take and return sets make the bitmap change equal
            // to this count delta. The population starts at N_CELL on reset.
            if (history && rst_n) begin
                a_cell_symbolic_bit_transition: assert (old_free[tracked_address] == expected_free_bit);
                a_cell_count_transition: assert (free_count == expected_free_count);
            end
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
