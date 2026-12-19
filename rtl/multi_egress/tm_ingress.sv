// Standalone ingress boundary. The callers own pools, links, and queue state.
module tm_ingress #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`define TM_MULTI_ANSI_TYPES
`include "tm_payload_types.svh"
    ,
`include "tm_ingress_types.svh"
`undef TM_MULTI_ANSI_TYPES
) (
    input logic clk, rst_n, initialized, running, dynamic_policy,
    input tm_multi_fixed::ingress_t [N_RX-1:0] ingress,
    output logic [N_RX-1:0] ingress_ready,
    output tm_multi_fixed::disposition_t [N_RX-1:0] disposition,
    input admission_policy_t [N_Q-1:0] policy,
    input cell_count_t unreserved,
    /* verilator lint_off UNUSEDSIGNAL */
    input cell_count_t free_cells, reserved_free,
    /* verilator lint_on UNUSEDSIGNAL */
    input desc_count_t free_desc,
    input cell_count_t [N_Q-1:0] held,
    // Ranks and the physical count are available for passive assertions.
    /* verilator lint_off UNUSEDSIGNAL */
    input logic [N_RX-1:0] rank_valid,
    input desc_id_t [N_RX-1:0] rank_id,
    /* verilator lint_on UNUSEDSIGNAL */
    input desc_id_t [N_RX-1:0] grant_desc,
    output logic [N_RX-1:0] reserve_commit,
    output cell_count_t [N_RX-1:0] reserve_cells,
    output qid_t [N_RX-1:0] reserve_qid,

    output logic write_offer,
    input logic write_accept,
    input cell_id_t write_id,
    output payload_write_t committed_write,
    output cell_append_t committed_append,
    output queue_publication_t publication,

    output cell_lookup_t cleanup_lookup,
    input cell_id_t cleanup_next,
    output logic cleanup_present, cleanup_has_cell, cleanup_done,
    output cell_id_t cleanup_cell,
    output qid_t cleanup_qid,
    output desc_id_t cleanup_desc,
    output cell_count_t cleanup_released,

    output logic idle,
    output logic [N_RX-1:0] capture_push,
    output logic [N_RX-1:0][7:0] capture_class,
    output admission_decision_t [N_RX-1:0] decision
);
`include "tm_multi_validate.svh"

    typedef struct packed {
        logic present;
        rx_id_t ingress;
    } grant_t;

    logic active;
    header_candidate_t [N_RX-1:0] candidate;
    admission_decision_t [N_RX-1:0] local_decision;
    desc_id_t [N_RX-1:0] local_desc;
    logic [N_RX-1:0] lane_idle, staged_ready, cleanup_pending;
    cell_payload_t [N_RX-1:0] staged_payload;
    logic [N_RX-1:0] link_needed;
    cell_id_t [N_RX-1:0] link_predecessor;
    abort_context_t [N_RX-1:0] cleanup;
    queue_publication_t [N_RX-1:0] final_write;
    status_slot_t [N_RX-1:0] final_slot;
    queue_publication_t publication_q, final_record;
    logic publication_valid_q;
    status_slot_t publication_slot_q;
    rx_id_t write_cursor_q, cleanup_cursor_q;
    grant_t write_grant, cleanup_grant;

    assign active = rst_n && initialized && running;
    assign idle = (&lane_idle) && !publication_valid_q;

    tm_ingress_admission #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) admission (
        .clk, .rst_n, .active, .dynamic_policy, .unreserved, .free_desc, .held,
        .policy, .candidate, .decision, .reserve_commit, .reserve_cells, .reserve_qid
    );

    // Route the pool's ordered projection back to the physical lane.
    always_comb begin
        local_decision = '0;
        local_desc = '0;
        for (int lane = 0; lane < N_RX; lane++) begin
            if (decision[lane].present) begin
                local_decision[decision[lane].ingress] = decision[lane];
                local_desc[decision[lane].ingress] = grant_desc[lane];
            end
        end
    end

    function automatic grant_t rotate(
        input logic [N_RX-1:0] eligible, input rx_id_t start
    );
        grant_t winner;
        rx_id_t port;
        winner = '0;
        for (int offset = 0; offset < N_RX; offset++) begin
            port = start + rx_id_t'(offset);
            if (!winner.present && eligible[port]) winner = '{present: 1'b1, ingress: port};
        end
        return winner;
    endfunction

    assign write_grant = active ? rotate(staged_ready, write_cursor_q) : '0;
    assign cleanup_grant = active ? rotate(cleanup_pending, cleanup_cursor_q) : '0;

    // Offer depends only on old staging. A coincident format abort retains
    // any committed prefix write and transfers the resulting chain to cleanup.
    assign write_offer = write_grant.present;
    always_comb begin
        committed_write = '0;
        committed_append = '0;
        if (write_offer && write_accept) begin
            committed_write = '{
                enable: 1'b1, address: write_id, data: staged_payload[write_grant.ingress]
            };
            if (link_needed[write_grant.ingress]) begin
                committed_append = '{
                    enable: 1'b1, predecessor: link_predecessor[write_grant.ingress],
                    successor: write_id
                };
            end
        end
    end

    always_comb begin : cleanup_action
        cleanup_present = cleanup_grant.present;
        cleanup_has_cell = cleanup_present && cleanup[cleanup_grant.ingress].remaining != '0;
        cleanup_done = cleanup_present && cleanup[cleanup_grant.ingress].remaining <= cell_count_t'(1);
        cleanup_cell = cleanup_has_cell ? cleanup[cleanup_grant.ingress].head : '0;
        cleanup_lookup = '{
            enable: cleanup_present && cleanup[cleanup_grant.ingress].remaining > cell_count_t'(1),
            address: cleanup_cell
        };
        cleanup_qid = cleanup_present ? cleanup[cleanup_grant.ingress].owner.qid : '0;
        cleanup_desc = cleanup_present ? cleanup[cleanup_grant.ingress].owner.desc : '0;
        cleanup_released = cleanup_done ? cleanup[cleanup_grant.ingress].owner.cells : '0;
    end

    always_comb begin
        final_record = final_write[write_grant.ingress];
        final_record.metadata.source = write_grant.ingress;
        publication = '0;
        if (active && publication_valid_q) begin
            publication = publication_q;
            publication.present = 1'b1;
            publication.metadata.mark_request = policy[publication_q.qid].ecn_enable &&
                held[publication_q.qid] >= policy[publication_q.qid].ecn_threshold &&
                (^publication_q.metadata.original_ecn);
        end
    end

    for (genvar port = 0; port < N_RX; port++) begin : g_ingress
        wire local_write = write_accept && write_offer && write_grant.ingress == rx_id_t'(port);
        wire local_cleanup = cleanup_grant.present && cleanup_grant.ingress == rx_id_t'(port);
        wire local_publish = publication.present && publication.metadata.source == rx_id_t'(port);
        assign cleanup_pending[port] = cleanup[port].pending;

        tm_ingress_lane #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) lane (
            .clk, .rst_n, .active, .ingress(ingress[port]), .ingress_ready(ingress_ready[port]),
            .disposition(disposition[port]), .candidate(candidate[port]),
            .decision(local_decision[port]), .grant_desc(local_desc[port]),
            .staged_ready(staged_ready[port]), .staged_payload(staged_payload[port]),
            .write_take(local_write), .write_id, .link_needed(link_needed[port]),
            .link_predecessor(link_predecessor[port]), .final_write(final_write[port]),
            .final_slot(final_slot[port]), .publish_done(local_publish),
            .publish_slot(publication_slot_q), .cleanup_q(cleanup[port]),
            .cleanup_take(local_cleanup), .cleanup_done(local_cleanup && cleanup_done),
            .cleanup_next, .idle(lane_idle[port]), .capture_push(capture_push[port]),
            .capture_class(capture_class[port])
        );
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_cursor_q <= '0;
            cleanup_cursor_q <= '0;
            publication_valid_q <= 1'b0;
        end else begin
            if (write_grant.present) write_cursor_q <= write_grant.ingress + rx_id_t'(1);
            if (cleanup_grant.present) cleanup_cursor_q <= cleanup_grant.ingress + rx_id_t'(1);
            publication_valid_q <= final_record.present;
        end
    end

    always_ff @(posedge clk) begin
        if (final_record.present) begin
            publication_q <= final_record;
            publication_slot_q <= final_slot[write_grant.ingress];
        end
    end

`ifdef TM_INGRESS_ASSERTIONS
    logic expected_publication;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) expected_publication <= 1'b0;
        else expected_publication <= final_record.present;
    end
    always @(posedge clk) begin : check_actions
        int unsigned ranks, cells;
        ranks = 0;
        cells = 0;
        if (active) begin
            for (int lane = 0; lane < N_RX; lane++) begin
                if (reserve_commit[lane]) begin
                    assert_project_rank: assert (ranks < N_RX && rank_valid[ranks] &&
                        grant_desc[lane] == rank_id[ranks]);
                    for (int prior = 0; prior < lane; prior++) begin
                        assert_distinct_grants: assert (!reserve_commit[prior] ||
                            grant_desc[prior] != grant_desc[lane]);
                    end
                    ranks++;
                    cells += int'(reserve_cells[lane]);
                end
            end
            assert_reserve_bounds: assert (cells <= int'(unreserved) && ranks <= int'(free_desc));
            assert_guaranteed_write: assert (!write_offer ||
                (write_accept && free_cells != '0 && reserved_free != '0));
            assert_exact_write: assert (committed_write.enable == (write_offer && write_accept));
            assert_append_address: assert (!committed_append.enable ||
                (committed_write.enable && committed_write.address == committed_append.successor));
            assert_publication_timing: assert (publication.present == expected_publication);
            assert_cleanup_work_conserving: assert (cleanup_grant.present == (|cleanup_pending));
            assert_cleanup_physical: assert (!cleanup_lookup.enable ||
                (cleanup_has_cell && !cleanup_done && cleanup_lookup.address == cleanup_cell));
            assert_cleanup_credit: assert (!cleanup_done || cleanup_released != '0);
        end else begin
            assert_actions_suppressed: assert (!(|ingress_ready) && !(|reserve_commit) &&
                !write_offer && !committed_write.enable && !committed_append.enable &&
                !cleanup_present && !publication.present);
        end
    end
`endif
endmodule
