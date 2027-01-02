// Legal callers for a production RX boundary without downstream TX.
module ingress_component_dut #(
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
    input admission_policy_t [N_Q-1:0] policy,
    input logic [N_TX-1:0] retire_ready,
    output logic [N_RX-1:0] ingress_ready,
    output tm_multi_fixed::disposition_t [N_RX-1:0] disposition,
    output logic initialized, running, idle,
    output cell_count_t free_cells, unreserved, reserved_free,
    output desc_count_t free_desc,
    output cell_count_t [N_Q-1:0] held,
    output logic [N_RX-1:0] capture_push,
    output logic [N_RX-1:0][7:0] capture_class,
    output admission_decision_t [N_RX-1:0] decision,
    output queue_publication_t publication
);
    import ingress_live_fixture_pkg::ingress_pool_responder;
    import ingress_raw_pkg::pool_t;

    logic [N_RX-1:0] reserve_commit, rank_valid;
    cell_count_t [N_RX-1:0] reserve_cells;
    qid_t [N_RX-1:0] reserve_qid;
    desc_id_t [N_RX-1:0] rank_id, grant_desc;
    logic write_offer, write_accept, rx_idle;
    cell_id_t write_id;
    payload_write_t committed_write, ram_write;
    cell_append_t committed_append;
    cell_lookup_t cleanup_lookup;
    cell_id_t cleanup_next, cleanup_cell;
    qid_t cleanup_qid;
    desc_id_t cleanup_desc;
    cell_count_t cleanup_released;
    logic cleanup_present, cleanup_has_cell, cleanup_done;

    logic [N_TX-1:0] tx_present, tx_final;
    cell_id_t [N_TX-1:0] tx_cell;
    qid_t [N_TX-1:0] tx_qid;
    desc_id_t [N_TX-1:0] tx_desc;

    queue_publication_t accepted_publication;
    logic active;
    cell_id_t successor[N_CELL];
    cell_payload_t payload[N_CELL];

    class legal_queue;
        queue_publication_t pending[$];
        queue_publication_t current;
        cell_id_t next_cell;
        cell_count_t remaining;
    endclass
    legal_queue queues[N_TX];
    queue_publication_t [N_TX-1:0] retiring;
    cell_id_t [N_TX-1:0] retiring_cell;
    cell_count_t [N_TX-1:0] retiring_count;
    queue_dispatch_t [N_TX-1:0] caller_dispatch;
    cell_lookup_t [N_TX-1:0] tx_lookup;
    cell_id_t [N_TX-1:0] tx_successor;

    assign idle = initialized && rx_idle && unreserved == cell_count_t'(N_CELL) &&
                  free_desc == desc_count_t'(N_DESC);
    assign active = rst_n && initialized && running;
    assign cleanup_next = cleanup_lookup.enable ? successor[cleanup_lookup.address] : '0;
    assign ram_write = committed_write;
    always_comb begin
        accepted_publication = publication;
        accepted_publication.present = active && publication.present;
    end

    for (genvar p = 0; p < N_TX; p++) begin : g_returns
        assign tx_present[p] = active && retire_ready[p] && retiring_count[p] != '0;
        assign tx_final[p] = tx_present[p] && retiring_count[p] == cell_count_t'(1);
        assign tx_cell[p] = retiring_cell[p];
        assign tx_desc[p] = retiring[p].desc;
        assign tx_qid[p] = retiring[p].qid;
        assign tx_lookup[p] = '{enable: tx_present[p] && !tx_final[p], address: tx_cell[p]};
        assign tx_successor[p] = tx_lookup[p].enable ? successor[tx_lookup[p].address] : '0;
    end

    always @(posedge clk or negedge rst_n) begin : legal_consumer
        if (!rst_n) begin
            retiring <= '0;
            retiring_count <= '0;
            retiring_cell <= '0;
            caller_dispatch <= '0;
            foreach (queues[p])
                queues[p] = new;
        end else begin
            for (int p = 0; p < N_TX; p++) begin
                caller_dispatch[p] <= '0;
                if (tx_present[p]) begin
                    queues[p].remaining--;
                    if (queues[p].remaining != '0)
                        queues[p].next_cell = tx_successor[p];
                end
                if (queues[p].remaining == '0 && queues[p].pending.size() != 0) begin
                    queues[p].current = queues[p].pending.pop_front();
                    queues[p].remaining = queues[p].current.metadata.cells;
                    queues[p].next_cell = queues[p].current.metadata.first_cell;
                    caller_dispatch[p] <= '{present: 1'b1, qid: queues[p].current.qid, desc: queues[p].current.desc};
                end
                retiring[p] <= queues[p].current;
                retiring_count[p] <= queues[p].remaining;
                retiring_cell[p] <= queues[p].next_cell;
            end
            if (accepted_publication.present)
                queues[int'(accepted_publication.qid) / N_CLASS].pending.push_back(accepted_publication);
        end
    end

    always @(posedge clk) begin
        if (ram_write.enable)
            payload[ram_write.address] <= ram_write.data;
        if (committed_append.enable)
            successor[committed_append.predecessor] <= committed_append.successor;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            running <= 0;
        else
            running <= initialized && run_enable;
    end

    tm_ingress #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) rx (
        .clk, .rst_n, .initialized, .running, .dynamic_policy, .ingress, .ingress_ready,
        .disposition, .policy, .free_cells, .unreserved, .reserved_free, .free_desc, .held,
        .rank_valid, .rank_id, .grant_desc, .reserve_commit, .reserve_cells, .reserve_qid,
        .write_offer, .write_accept, .write_id, .committed_write, .committed_append, .publication,
        .cleanup_lookup, .cleanup_next, .cleanup_present, .cleanup_has_cell, .cleanup_done,
        .cleanup_cell, .cleanup_qid, .cleanup_desc, .cleanup_released, .idle(rx_idle),
        .capture_push, .capture_class, .decision
    );

`ifdef TM20_REAL_POOLS
    cell_count_t pool_free, pool_unreserved, pool_reserved_free;
    desc_count_t pool_free_desc;
    cell_count_t [N_Q-1:0] pool_held;
    assign free_cells = initialized ? pool_free : '0;
    assign unreserved = initialized ? pool_unreserved : '0;
    assign reserved_free = initialized ? pool_reserved_free : '0;
    assign free_desc = initialized ? pool_free_desc : '0;
    assign held = initialized ? pool_held : '0;

    tm_resource_pools #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) pools (
        .clk, .rst_n, .reserve_commit, .reserve_cells, .reserve_qid, .rank_valid, .rank_id,
        .grant_desc, .write_offer, .write_accept, .write_id,
        .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc,
        .cleanup_present, .cleanup_has_cell, .cleanup_done, .cleanup_cell, .cleanup_qid,
        .cleanup_desc, .cleanup_released, .ready(initialized), .free_cells(pool_free),
        .unreserved(pool_unreserved), .reserved_free(pool_reserved_free),
        .free_desc(pool_free_desc), .held(pool_held)
    );
`else
    ingress_pool_responder pool;
    pool_t counts;
    logic modeled_address_valid;
    assign write_accept = write_offer && modeled_address_valid;
    assign free_cells = cell_count_t'(counts.physical_free);
    assign unreserved = cell_count_t'(counts.unreserved);
    assign reserved_free = cell_count_t'(counts.reserved_free);
    assign free_desc = desc_count_t'(counts.free_desc);
    for (genvar q = 0; q < N_Q; q++) begin : g_held
        assign held[q] = cell_count_t'(counts.held[q]);
    end

    always_comb begin
        int rank;
        grant_desc = '0;
        rank = 0;
        for (int j = 0; j < N_RX; j++) begin
            if (reserve_commit[j]) begin
                grant_desc[j] = rank_id[rank];
                rank++;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin : allocator_caller
        logic [ingress_raw_pkg::PORTS-1:0] next_valid;
        logic [ingress_raw_pkg::PORTS-1:0][7:0] next_ids;
        int address;
        if (!rst_n) begin
            pool = new(N_CELL, N_DESC);
            initialized <= 0;
            counts <= '0;
            rank_id <= '0;
            rank_valid <= '0;
            write_id <= '0;
            modeled_address_valid <= 0;
        end else begin
            if (!initialized) begin
                pool.initialize();
                initialized <= 1;
            end else begin
                if (write_accept) begin
                    int accepted_address;
                    accepted_address = pool.allocate_write();
                    if (accepted_address != int'(write_id))
                        $fatal(1, "CALLER_ALLOCATION");
                end
                for (int j = 0; j < N_RX; j++)
                    if (reserve_commit[j])
                        pool.reserve(int'(grant_desc[j]), int'(reserve_qid[j]), int'(reserve_cells[j]));
                for (int p = 0; p < N_TX; p++) begin
                    if (tx_present[p])
                        pool.release_cell(int'(tx_cell[p]), int'(tx_qid[p]), 0);
                    if (tx_final[p])
                        pool.finish_descriptor(int'(tx_desc[p]), int'(tx_qid[p]), 0);
                end
                if (cleanup_present && cleanup_has_cell)
                    pool.release_cell(int'(cleanup_cell), int'(cleanup_qid), 1);
                if (cleanup_present && cleanup_done)
                    pool.finish_descriptor(int'(cleanup_desc), int'(cleanup_qid), int'(cleanup_released));
            end
            pool.offer_old_ranks(N_RX, next_valid, next_ids);
            address = pool.old_write_address();
            counts <= pool.counts;
            rank_valid <= next_valid[N_RX-1:0];
            for (int j = 0; j < N_RX; j++)
                rank_id[j] <= desc_id_t'(next_ids[j]);
            write_id <= cell_id_t'(address);
            modeled_address_valid <= address >= 0;
        end
    end
`endif
endmodule
