module ingress_production_formal #(
    parameter int CHECK_GROUP = 0,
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
)(
    input logic clk, rst_n, run_enable, dynamic_policy,
    input tm_multi_fixed::ingress_t [N_RX-1:0] ingress,
    input admission_policy_t [N_Q-1:0] policy,
    input logic [N_TX-1:0] egress_ready,
    input cell_payload_t ram_data,
    input cell_payload_t alternate_ram_data,
    input logic [N_TX-1:0][2:0][20:0] alternate_frame_fields,
    input desc_id_t witness,
    input desc_id_t other_assignment_descriptor,
    input cell_id_t link_witness, adjacent_witness,
    input cell_count_t assignment_ordinal, assignment_extent,
    input cell_count_t other_assignment_ordinal,
    input rx_id_t ingress_witness,
    input qid_t queue_witness,
    input tx_id_t egress_witness,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] legal_queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] legal_port_config
);
    import tm_multi_fixed::*;
    localparam bit VARIABLE_SCHEDULER = CHECK_GROUP inside {8, 9, 10, 11, 15, 17, 23, 24, 36, 37, 38, 39, 40, 42, 43, 44, 46,
                                                          48, 49, 51, 53, 56, 60, 68, 74, 75, 76, 79, 88, 92, 99, 102,
                                                          105, 106, 107, 110, 113, 114, 117, 122, 125, 126, 131, 133,
                                                          136, 139, 140, 141, 142, 143, 153, 158, 165, 171, 174, 187, 188, 189,
                                                          190, 191, 194, 198, 201, 206, 210, 211, 214};
    localparam int FRAME_CELLS = (MAX_FRAME_BYTES + 63) / 64;
    logic [N_RX-1:0] ingress_ready, capture_push;
    logic [N_RX-1:0][7:0] capture_class;
    disposition_t [N_RX-1:0] disposition;
    admission_decision_t [N_RX-1:0] decision;
    queue_publication_t publication;
    tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config;
    tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config;
    egress_t [N_TX-1:0] egress;
    logic initialized, running, idle;
    cell_count_t free_cells, unreserved, reserved_free;
    cell_count_t [N_Q-1:0] held;
    desc_count_t free_desc;
    payload_write_t ram_write;
    payload_read_t ram_read;

    function automatic bit legal_bucket(tm_scheduler_pkg::bucket_config_t bucket);
        return bucket.rate <= 20'(MAX_RATE) &&
               (!bucket.enabled || (bucket.rate > 0 && bucket.capacity >= 16'(MAX_FRAME_BYTES)));
    endfunction
    if (VARIABLE_SCHEDULER) begin : g_variable_scheduler
        assign queue_config = legal_queue_config;
        assign port_config = legal_port_config;
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            always @(posedge clk) if (rst_n)
                assume (int'($unsigned(queue_config[q].quantum)) inside {[MIN_QUANTUM:MAX_QUANTUM]} &&
                        legal_bucket(queue_config[q].bucket));
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_port
            always @(posedge clk) if (rst_n)
                assume (port_config[p].mode inside {PURE_DRR, PACKET_RR, STRICT_DRR} &&
                        legal_bucket(port_config[p].bucket));
        end
    end else begin : g_fixed_scheduler
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            assign queue_config[q] = '{quantum: 13'd1536, default: '0};
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_port
            assign port_config[p] = '{mode: PACKET_RR, default: '0};
        end
    end

    tm_packet_datapath #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .run_enable, .dynamic_policy, .ingress, .ingress_ready, .disposition, .policy,
        .queue_config, .port_config, .egress_ready, .egress, .initialized, .running, .idle,
        .free_cells, .unreserved, .reserved_free, .free_desc, .held, .capture_push, .capture_class,
        .decision, .publication, .ram_read, .ram_write, .ram_data
    );

    logic history = 0;
    logic [1:0] reset_age = 0;
    wire active = rst_n && initialized && running;
    always @(posedge clk) begin : legal_caller
        int protected_total;
        history <= 1;
        if (!rst_n)
            reset_age <= reset_age == 2 ? 2 : reset_age + 2'd1;
        else
            reset_age <= 0;
        if (CHECK_GROUP inside {187, 190, 195, 198, 201, 204, 210, 214})
            assume (rst_n);
        if (CHECK_GROUP inside {190, 195, 198, 201, 204, 210, 214})
            assume (initialized);
        if (!history) begin
            if (!(CHECK_GROUP inside {187, 190, 195, 198, 201, 204, 210, 214}))
                assume (!rst_n);
        end else begin
            assume (witness == $past(witness));
            if (CHECK_GROUP inside {56, 102, 126, 127, 128, 153, 154, 155, 158, 159, 160})
                assume (link_witness == $past(link_witness));
            if (CHECK_GROUP inside {171, 172, 173})
                assume ($stable(ingress_witness));
            if (CHECK_GROUP == 174)
                assume ($stable({queue_witness, egress_witness}));
            if (CHECK_GROUP inside {153, 154, 155})
                assume ($stable(adjacent_witness));
            if (CHECK_GROUP == 198)
                assume ($stable({ingress_witness, egress_witness}));
            if (CHECK_GROUP inside {201, 202})
                assume ($stable({other_assignment_descriptor, assignment_ordinal, other_assignment_ordinal}));
            if (CHECK_GROUP == 203)
                assume ($stable(assignment_ordinal));
            if (CHECK_GROUP == 212)
                assume ($stable(ingress_witness));
            if (CHECK_GROUP inside {217, 218})
                assume ($stable(egress_witness));
            if (rst_n && !$past(rst_n))
                assume (reset_age == 2);
            // The focused prefix witness fixes RUN and the complete policy
            // for the entire active epoch, so these are already satisfied.
            if (!(CHECK_GROUP inside {50, 57}) && rst_n && $past(rst_n) && initialized) begin
                if (!idle) assume ($stable(run_enable));
                if (!idle || running) assume ($stable({policy, dynamic_policy}));
                if (VARIABLE_SCHEDULER && (!idle || running))
                    assume ($stable({queue_config, port_config}));
            end
            if (!(CHECK_GROUP inside {50, 57}) && rst_n && $past(rst_n) && running && !run_enable)
                assume (idle && !(|capture_push));
        end
        protected_total = 0;
        for (int q = 0; q < N_Q; q++) begin
            assume (int'(policy[q].limit) <= N_CELL && int'(policy[q].minimum) <= N_CELL &&
                    int'(policy[q].alpha) <= 4096 && int'(policy[q].ecn_threshold) <= N_CELL &&
                    policy[q].ecn_threshold != '0);
            protected_total += int'(policy[q].minimum);
        end
        assume (protected_total <= N_CELL);
    end

    if (CHECK_GROUP == 56) begin : g_cell_link_memory
        wire cell_append_t append = dut.pooled.system.link_append;
        wire cell_lookup_t tx = dut.pooled.system.tx_lookup;
        wire cell_lookup_t reclaim = dut.pooled.system.abort_lookup;
        cell_id_t expected_successor;
        logic has_committed_link;

        // Compare both real read ports with the last accepted append to an
        // arbitrary address. If the same edge appends, the checks still use
        // the old, independently sampled successor.
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                expected_successor <= '0;
                has_committed_link <= 0;
            end else if (append.enable && append.predecessor == link_witness) begin
                expected_successor <= append.successor;
                has_committed_link <= 1;
            end
        end

        always @(posedge clk) if (history && rst_n && has_committed_link) begin
            a_committed_successor_survives_other_appends: assert (
                dut.pooled.system.links.successors[link_witness] == expected_successor);
            a_cleanup_uses_old_committed_successor: assert (!reclaim.enable || reclaim.address != link_witness ||
                dut.cleanup_next == expected_successor);
            a_tx_uses_old_committed_successor: assert (!tx.enable || tx.address != link_witness ||
                dut.pooled.system.tx_next == expected_successor);
        end
    end

    for (genvar p = 0; p < N_RX; p++) begin : g_source
        always @(posedge clk) if (history && rst_n && $past(rst_n && ingress[p].valid && !ingress_ready[p]))
            assume ($stable(ingress[p]));
    end

    logic [N_RX-1:0] mark, pending;
    desc_id_t [N_RX-1:0] abort_desc, staged_desc;
    cell_count_t [N_RX-1:0] cleanup_remaining;
    cell_id_t [N_RX-1:0] cleanup_head;
    cell_count_t [N_RX-1:0] abort_credit;
    for (genvar p = 0; p < N_RX; p++) begin : g_observe
        assign mark[p] = dut.rx.g_ingress[p].lane.abort_mark;
        assign pending[p] = dut.rx.g_ingress[p].lane.cleanup_q.pending;
        assign abort_desc[p] = dut.rx.g_ingress[p].lane.abort_owner.desc;
        assign abort_credit[p] = dut.rx.g_ingress[p].lane.abort_owner.cells;
        assign cleanup_remaining[p] = dut.rx.g_ingress[p].lane.cleanup_q.remaining;
        assign cleanup_head[p] = dut.rx.g_ingress[p].lane.cleanup_q.head;
        assign staged_desc[p] =
            dut.rx.g_ingress[p].lane.owner[dut.rx.g_ingress[p].lane.staged_head.slot].desc;
    end

    if (CHECK_GROUP inside {47, 207, 208, 213}) begin : g_zero_cell_deadline
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [3:0] startup = 0;
        logic cancel_pending = 0;
        logic [3:0] mark_history;
        logic released;
        ingress_t source;
        wire done = dut.cleanup_present && dut.cleanup_done && dut.rx.cleanup_grant.ingress == 0;
        wire physical_release = dut.pooled.pools.desc_present[N_TX];

        always_comb begin
            source = '0;
            if (startup == 8 || (CHECK_GROUP == 213 && startup == 9)) begin
                source.valid = 1;
                source.metadata.length = CHECK_GROUP == 208 ? 16'd65 : 16'd64;
                source.beat.keep = 8'hff;
                source.beat.last = 1;
            end
        end
        always @(posedge clk) begin
            if (startup != 15)
                startup <= startup + 1'b1;
            if (CHECK_GROUP == 213 && rst_n && witness[1] && $countones(pending) > 1)
                cancel_pending <= 1;
            assume (rst_n == (startup >= 2 && !cancel_pending));
            assume (run_enable == rst_n && !dynamic_policy);
            assume (ingress[0] == source);
        end
        for (genvar p = 1; p < N_RX; p++) begin : g_other_source
            always @(posedge clk)
                assume (ingress[p] == (CHECK_GROUP == 213 && witness[0] ? source : ingress_t'('0)));
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_static_queue
            always @(posedge clk) assume (policy[q] == STATIC_POLICY);
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                mark_history <= '0;
                released <= 0;
            end else begin
                mark_history <= {mark_history[2:0], mark[0]};
                if (done)
                    released <= 1;
            end
        end
        always @(posedge clk) if (CHECK_GROUP == 47 && history && rst_n) begin
            a_zero_cell_finishes_by_deadline: assert (!mark_history[3] || released || done);
            a_cleanup_descriptor_releases_once: assert (!released || !physical_release);
            c_zero_cell_mark: cover (mark[0] && !dut.write_accept);
            c_zero_cell_deadline_neighbor: cover (mark_history[3] && released && !pending[0]);
        end
        if (CHECK_GROUP == 213) begin : g_descriptor_return_witness
            wire desc_id_t returning_descriptor = dut.cleanup_desc;
            wire terminal_cleanup = dut.cleanup_present && dut.cleanup_done && physical_release;
            logic returned_to_pool;
            desc_id_t released_descriptor;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    returned_to_pool <= 0;
                    released_descriptor <= '0;
                end else if (terminal_cleanup && !returned_to_pool) begin
                    returned_to_pool <= 1;
                    released_descriptor <= returning_descriptor;
                end
            end
            always @(posedge clk) if (history && rst_n) begin
                c_descriptor_reused_on_first_old_free_edge: cover (!witness[0] && $past(rst_n && terminal_cleanup &&
                    !dut.pooled.pools.descriptors.free_bits[returning_descriptor]) &&
                    dut.reserve_commit[0] && dut.grant_desc[0] == $past(returning_descriptor) &&
                    dut.pooled.pools.descriptors.free_bits[dut.grant_desc[0]]);
                c_reused_descriptor_finishes_later_cleanup: cover (!witness[0] && returned_to_pool &&
                    terminal_cleanup && returning_descriptor == released_descriptor);
                c_cleanup_arbitrates_contending_contexts: cover (witness[0] && terminal_cleanup &&
                    $countones(pending) > 1);
            end
            always @(posedge clk) if (history)
                c_reset_cancels_pending_cleanup: cover (!rst_n && $past(rst_n && $countones(pending) > 1));
        end
    end

    if (CHECK_GROUP inside {0, 4, 8, 11, 17}) begin : g_cleanup
        logic [N_RX-1:0] expected_pending;
        rx_id_t cursor, winner, tracked_lane;
        logic any_work, watched_mark, watched_grant, watched_write, watched_return, tracked;
        cell_count_t new_reservation, granted_reservation;
        cell_count_t written, reclaimed, original_credit;
        logic [7:0] budget;
        cell_id_t assigned_cells[FRAME_CELLS];
        cell_count_t assigned_at_mark;
        logic watched_mark_seen, completed_before;
        logic done;
        rx_id_t watched_distance;
        int remaining_cleanup_rounds, cleanup_edges_needed;

        always_comb begin
            any_work = 0;
            winner = '0;
            for (int offset = 0; offset < N_RX; offset++) begin
                rx_id_t p;
                p = cursor + rx_id_t'(offset);
                if (active && expected_pending[p] && !any_work) begin
                    any_work = 1;
                    winner = p;
                end
            end
            watched_mark = 0;
            watched_grant = 0;
            new_reservation = '0;
            for (int j = 0; j < N_RX; j++) begin
                if (dut.reserve_commit[j] && dut.grant_desc[j] == witness) begin
                    watched_grant = 1;
                    new_reservation = dut.reserve_cells[j];
                end
            end
            for (int p = 0; p < N_RX; p++)
                watched_mark |= mark[p] && abort_desc[p] == witness;
        end
        assign watched_write = dut.write_accept && staged_desc[dut.rx.write_grant.ingress] == witness;
        assign watched_return = any_work && winner == tracked_lane && tracked;
        assign watched_distance = tracked_lane - cursor;
        assign remaining_cleanup_rounds = cleanup_remaining[tracked_lane] == 0 ? 0 :
                                          int'(cleanup_remaining[tracked_lane]) - 1;
        assign cleanup_edges_needed = N_RX * remaining_cleanup_rounds + int'(watched_distance) + 1;
        assign assigned_at_mark = (watched_grant ? cell_count_t'(0) : written) + cell_count_t'(watched_write);
        assign done = dut.cleanup_present && dut.cleanup_done;

        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                expected_pending <= '0;
                cursor <= '0;
                tracked <= 0;
                tracked_lane <= '0;
                original_credit <= '0;
                granted_reservation <= '0;
                written <= '0;
                reclaimed <= '0;
                budget <= '0;
                watched_mark_seen <= 0;
                completed_before <= 0;
            end else begin
                expected_pending <= (expected_pending & ~(N_RX'(done) << winner)) | mark;
                if (any_work)
                    cursor <= winner + rx_id_t'(1);
                if (watched_grant) begin
                    written <= '0;
                    granted_reservation <= new_reservation;
                end
                if (watched_write)
                    written <= written + cell_count_t'(1);
                for (int p = 0; p < N_RX; p++)
                    if (mark[p] && abort_desc[p] == witness) begin
                        tracked <= 1;
                        tracked_lane <= rx_id_t'(p);
                        original_credit <= abort_credit[p];
                        reclaimed <= '0;
                        budget <= assigned_at_mark == '0 ? 8'd4 : 8'(assigned_at_mark) << 2;
                        watched_mark_seen <= 1;
                    end
                if (tracked) begin
                    if (watched_return && dut.cleanup_has_cell)
                        reclaimed <= reclaimed + cell_count_t'(1);
                    if (watched_return && done) begin
                        tracked <= 0;
                        completed_before <= 1;
                    end else
                        budget <= budget - 8'd1;
                end
            end
        end
        always @(posedge clk) if (watched_write && int'(written) < FRAME_CELLS)
            assigned_cells[written] <= dut.write_id;

        always @(posedge clk) if (history && rst_n) begin
            a_cleanup_pending: assert (pending == expected_pending);
            a_cleanup_cursor: assert (dut.rx.cleanup_cursor_q == cursor);
            a_cleanup_rotation: assert (dut.cleanup_present == any_work &&
                       (!any_work || dut.rx.cleanup_grant.ingress == winner));
            a_cleanup_immediate: assert (!any_work || (done == (cleanup_remaining[winner] <= cell_count_t'(1))));
            a_cleanup_physical_count: assert (!any_work || dut.cleanup_has_cell == (cleanup_remaining[winner] != '0));
            if (CHECK_GROUP == 17)
                a_no_credit_release_before_done: assert (done || dut.cleanup_released == 0);
            if (CHECK_GROUP == 8) begin
                // The independent descriptor proof ties committed grants
                // to old-free IDs and staged writes to their live RX owner.
                // The per-lane reservation and accepted-write histories
                // check the installed mark record in groups 27 and 38.
                assume (!watched_grant || dut.pooled.pools.descriptors.free_bits[witness]);
                assume (!watched_write || !dut.pooled.pools.descriptors.free_bits[witness]);
                a_fresh_grant_excludes_old_assignment: assert (!(watched_grant && watched_write));
            end
            if (CHECK_GROUP == 0) begin
                a_mark_grant_excludes_old_write: assert (!(watched_grant && watched_write));
                for (int p = 0; p < N_RX; p++)
                    if (mark[p] && abort_desc[p] == witness)
                        assert (abort_credit[p] == (watched_grant ? new_reservation : granted_reservation));
                if ($past(rst_n && watched_mark))
                    a_marked_physical_prefix: assert (pending[tracked_lane] &&
                        cleanup_remaining[tracked_lane] == $past(assigned_at_mark));
            end
            if (CHECK_GROUP == 0) begin
                a_cleanup_mark_ownership: assert (!watched_mark || (!tracked && int'(assigned_at_mark) <= FRAME_CELLS));
                if (tracked) begin
                    a_tracked_cleanup_pending: assert (pending[tracked_lane]);
                    // Wait at most distance+1 for the next grant. Each
                    // further reclaim needs at most one rotation.
                    a_cleanup_budget_rank: assert (int'(budget) >= cleanup_edges_needed);
                    a_frame_deadline: assert (budget != '0 && (budget != 8'd1 || (watched_return && done)));
                end
            end
            if (CHECK_GROUP == 0) begin
                if (tracked) begin
                    a_frame_remaining: assert (pending[tracked_lane] && written >= reclaimed &&
                                                cleanup_remaining[tracked_lane] == written - reclaimed);
                    a_reclaim_address: assert (!watched_return || !dut.cleanup_has_cell ||
                                               (int'(reclaimed) < FRAME_CELLS &&
                                                dut.cleanup_cell == assigned_cells[reclaimed] &&
                                                dut.cleanup_cell == cleanup_head[tracked_lane]));
                    a_cleanup_release: assert (!watched_return || (dut.cleanup_desc == witness &&
                        dut.cleanup_released == (done ? original_credit : cell_count_t'(0))));
                    a_cleanup_lookup: assert (!watched_return ||
                        (dut.cleanup_lookup.enable == (written - reclaimed > cell_count_t'(1)) &&
                         (!dut.cleanup_lookup.enable ||
                          (dut.cleanup_lookup.address == dut.cleanup_cell &&
                           dut.cleanup_next == assigned_cells[reclaimed + cell_count_t'(1)]))));
                end
                c_zero_cell_done: cover (watched_return && done && written == '0);
                c_multi_cell_done: cover (watched_return && done && written > cell_count_t'(1));
                c_prefix_commits_on_mark: cover (watched_write && watched_mark);
                c_contended: cover (watched_return && $countones(pending) > 1);
                c_repeated_turnover: cover (completed_before && watched_return && done);
            end
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_progress
            wire selected = any_work && winner == rx_id_t'(p);
            wire rx_id_t distance = rx_id_t'(p) - cursor;
            wire draining = dut.rx.g_ingress[p].lane.drain_q;
            wire service_first = dut.rx.g_ingress[p].lane.service_first_q;
            always @(posedge clk) if (history && rst_n) begin
                a_cleanup_no_run_pause: assert (!pending[p] || active);
                a_cleanup_holds_receive_boundary: assert (!pending[p] || draining || service_first);
                a_cleanup_no_replacement_mark: assert (!(pending[p] && mark[p]));
                if ($past(rst_n && pending[p] && !selected)) begin
                    a_cleanup_distance_decreases: assert (distance < $past(distance));
                    a_cleanup_unselected_stable: assert (pending[p] &&
                                                          cleanup_remaining[p] == $past(cleanup_remaining[p]));
                end
                if ($past(rst_n && pending[p] && selected && !done))
                    a_cleanup_one_cell_progress: assert (pending[p] &&
                        cleanup_remaining[p] == $past(cleanup_remaining[p]) - cell_count_t'(1));
            end
            if (CHECK_GROUP == 17) begin : g_installed_owner_release
                wire receive_owner_t installed_owner = dut.rx.g_ingress[p].lane.cleanup_q.owner;
                always @(posedge clk) if (history && rst_n) begin
                    if (selected) begin
                        a_cleanup_keeps_installed_identity: assert (dut.cleanup_desc == installed_owner.desc &&
                                                                     dut.cleanup_qid == installed_owner.qid);
                        a_terminal_releases_installed_credit: assert (!done || dut.cleanup_released == installed_owner.cells);
                        a_reclaim_installed_head: assert (!dut.cleanup_has_cell || dut.cleanup_cell == cleanup_head[p]);
                        a_cleanup_looks_up_nonfinal: assert (dut.cleanup_lookup.enable == (cleanup_remaining[p] > 1) &&
                            (!dut.cleanup_lookup.enable || dut.cleanup_lookup.address == cleanup_head[p]));
                    end
                    if ($past(rst_n && pending[p] && !(selected && done)))
                        a_installed_owner_stays_live: assert (pending[p] && installed_owner == $past(installed_owner));
                    if ($past(rst_n && selected && !done))
                        a_cleanup_follows_old_successor: assert (cleanup_head[p] == $past(dut.cleanup_next));
                    if ($past(rst_n && selected && done))
                        a_terminal_clears_context: assert (!pending[p]);
                end
            end
            if (CHECK_GROUP == 11) begin : g_installed_deadline
                // This partition begins at installation. Cover the full
                // encoded counter range until the mark-to-count proof holds.
                localparam int BUDGET_WIDTH = $bits(cell_count_t) + 2;
                logic previously_pending;
                logic [BUDGET_WIDTH-1:0] remaining_edges;
                int edge_budget, rounds_after_next_grant, service_rank;

                always_comb begin
                    rounds_after_next_grant = cleanup_remaining[p] == 0 ? 0 :
                                              int'(cleanup_remaining[p]) - 1;
                    service_rank = N_RX * rounds_after_next_grant + int'(distance) + 1;
                    edge_budget = int'(remaining_edges);
                    if (!previously_pending)
                        edge_budget = 4 * (cleanup_remaining[p] == 0 ? 1 : int'(cleanup_remaining[p]));
                end

                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        previously_pending <= 0;
                        remaining_edges <= '0;
                    end else begin
                        previously_pending <= pending[p];
                        remaining_edges <= !pending[p] || (selected && done) ? '0 : BUDGET_WIDTH'(edge_budget - 1);
                    end
                end

                always @(posedge clk) if (history && rst_n && pending[p]) begin
                    if (!previously_pending)
                        a_enqueued_on_mark: assert ($past(mark[p]));
                    a_installed_count_budget: assert (edge_budget >= service_rank);
                    a_installed_count_deadline: assert (edge_budget > 0 &&
                        (edge_budget != 1 || (selected && done)));
                end
            end
        end
        if (CHECK_GROUP == 0)
            always @(posedge clk) if (history)
                c_reset_pending: cover (!rst_n && $past(rst_n && watched_mark_seen && tracked));
    end


    if (CHECK_GROUP == 21) begin : g_credit_deltas
        ingress_pool_delta_check #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) check_deltas (
            .clk, .rst_n, .ready(dut.pooled.pools.ready), .write_accept(dut.write_accept),
            .reserve_commit(dut.reserve_commit), .reserve_cells(dut.reserve_cells), .reserve_qid(dut.reserve_qid),
            .tx_present(dut.pooled.tx_present), .tx_qid(dut.pooled.tx_qid), .cleanup_present(dut.cleanup_present),
            .cleanup_has_cell(dut.cleanup_has_cell), .cleanup_done(dut.cleanup_done), .cleanup_qid(dut.cleanup_qid),
            .cleanup_released(dut.cleanup_released), .free_cells, .unreserved, .held
        );
    end

    if (CHECK_GROUP inside {79, 80, 81}) begin : g_credit_event_projection
        wire [N_RX-1:0] writes, reclaims, completes, grants;
        for (genvar rank = 0; rank < N_RX; rank++) begin : g_rank
            always @(posedge clk) if (history && rst_n) begin
                a_rank_grant_is_a_reservation: assert (dut.reserve_commit[rank] ==
                    (decision[rank].present && decision[rank].result == RX_GRANT));
                a_rank_has_decided_demand: assert (!dut.reserve_commit[rank] ||
                    dut.reserve_cells[rank] == decision[rank].requested);
            end
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_PROJECTION_LANE dut.rx.g_ingress[p].lane
            wire [N_RX-1:0] routed;
            assign writes[p] = `TM20_PROJECTION_LANE.write_take;
            assign reclaims[p] = `TM20_PROJECTION_LANE.cleanup_take && cleanup_remaining[p] != 0;
            assign completes[p] = `TM20_PROJECTION_LANE.cleanup_done;
            assign grants[p] = `TM20_PROJECTION_LANE.owner_insert;
            for (genvar rank = 0; rank < N_RX; rank++) begin : g_rank
                assign routed[rank] = dut.reserve_commit[rank] && decision[rank].ingress == rx_id_t'(p);
                always @(posedge clk) if (history && rst_n)
                    a_lane_installs_rank_demand: assert (!routed[rank] ||
                        `TM20_PROJECTION_LANE.granted_owner.cells == dut.reserve_cells[rank]);
            end
            always @(posedge clk) if (history && rst_n) begin
                a_lane_grant_is_unique: assert ($onehot0(routed) && grants[p] == (|routed));
                a_cleanup_releases_installed_demand: assert (!completes[p] ||
                    dut.cleanup_released == `TM20_PROJECTION_LANE.cleanup_q.owner.cells);
            end
            `undef TM20_PROJECTION_LANE
        end
        always @(posedge clk) if (history && rst_n) begin
            a_physical_write_updates_one_lane: assert ($countones(writes) == int'(dut.write_accept));
            a_physical_cleanup_updates_one_lane: assert (
                $countones(reclaims) == int'(dut.cleanup_present && dut.cleanup_has_cell));
            a_terminal_cleanup_updates_one_lane: assert (
                $countones(completes) == int'(dut.cleanup_present && dut.cleanup_done));
            a_no_lane_updates_before_pools_ready: assert (dut.pooled.pools.ready ||
                !(|{writes, reclaims, completes, grants}));
            a_public_credit_follows_initialization: assert (
                reserved_free == (initialized ? dut.pooled.pools.reserved_free : '0));
            a_stage_offer_has_closed_head: assert (!dut.write_offer || (|dut.rx.staged_ready));
        end
    end

    if (CHECK_GROUP inside {75, 76, 77, 78}) begin : g_reserved_transition
        wire cell_count_t physical_free = dut.pooled.pools.free_cells;
        wire cell_count_t unreserved_credit = dut.pooled.pools.unreserved;
        wire cell_count_t pool_reserved = dut.pooled.pools.reserved_free;
        cell_count_t reserved_delta, next_free, next_unreserved;
        always_comb begin
            cell_count_t admitted, retired, reclaimed, released;
            admitted = '0;
            retired = cell_count_t'($countones(dut.pooled.tx_present));
            reclaimed = cell_count_t'(dut.cleanup_present && dut.cleanup_has_cell);
            released = (dut.cleanup_present && dut.cleanup_done) ? dut.cleanup_released : '0;
            for (int rank = 0; rank < N_RX; rank++)
                if (dut.reserve_commit[rank])
                    admitted += dut.reserve_cells[rank];
            reserved_delta = '0;
            next_free = physical_free;
            next_unreserved = unreserved_credit;
            if (dut.pooled.pools.ready) begin
                reserved_delta = admitted - cell_count_t'(dut.write_accept) + reclaimed - released;
                next_free += retired + reclaimed - cell_count_t'(dut.write_accept);
                next_unreserved += retired + released - admitted;
            end
        end

        if (CHECK_GROUP == 75) begin : g_counter_steps
            always @(posedge clk) if (history && rst_n) begin
                a_physical_free_delta: assert (physical_free ==
                    ($past(rst_n) ? $past(next_free) : cell_count_t'(N_CELL)));
                a_unreserved_delta: assert (unreserved_credit ==
                    ($past(rst_n) ? $past(next_unreserved) : cell_count_t'(N_CELL)));
                a_pool_difference: assert (pool_reserved == physical_free - unreserved_credit);
            end
        end else if (CHECK_GROUP inside {77, 78}) begin : g_edges
            always @(posedge clk) if (history && rst_n) begin
                if ($past(rst_n))
                    a_reserved_delta: assert (pool_reserved == $past(pool_reserved + reserved_delta));
                else
                    a_reserved_reset: assert (pool_reserved == 0);
            end
        end
    end

    if (CHECK_GROUP inside {77, 78, 80, 81, 108, 109, 115, 116}) begin : g_empty_abort_credit_witness
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        localparam int LENGTH = CHECK_GROUP inside {77, 80, 108, 115} ? 128 : 64;
        logic [3:0] startup = 0;
        ingress_t source;
        always_comb begin
            source = '0;
            if (startup == 8 || (CHECK_GROUP == 109 && startup == 12)) begin
                source.valid = 1;
                source.metadata.length = 16'(LENGTH);
                source.beat.keep = 8'hff;
                source.beat.last = 1;
            end
        end
        always @(posedge clk) begin
            if (startup != 15)
                startup <= startup + 1'b1;
            assume (rst_n == (startup >= 2));
            assume (run_enable == rst_n && !dynamic_policy);
            assume (ingress[0] == source);
            if (CHECK_GROUP inside {108, 109})
                assume (witness == 0);
            else if (CHECK_GROUP inside {77, 78, 80, 81})
                c_original_reservation_release: cover (dut.cleanup_present && dut.cleanup_done &&
                    !dut.cleanup_has_cell && int'(dut.cleanup_released) == LENGTH / 64);
        end
        for (genvar p = 1; p < N_RX; p++) begin : g_idle_source
            always @(posedge clk) assume (ingress[p] == '0);
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_static_queue
            always @(posedge clk) assume (policy[q] == STATIC_POLICY);
        end
    end

    if (CHECK_GROUP == 120) begin : g_all_return_lanes_witness
        localparam admission_policy_t WITNESS_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [1:0] startup = 0;
        logic [3:0] good_sent[N_RX], abort_sent;
        logic [N_TX-1:0] held_final;
        logic abort_cell_written;
        wire terminal = dut.cleanup_present && dut.cleanup_has_cell && dut.cleanup_done;

        for (genvar p = 0; p < N_TX; p++) begin : g_sink
            assign held_final[p] = egress[p].valid && egress[p].beat.last;
            always @(posedge clk) assume (egress_ready[p] == (!held_final[p] || terminal));
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            always @(posedge clk) assume (policy[q] == WITNESS_POLICY);
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_source
            ingress_t source;
            always_comb begin
                source = '0;
                source.beat.keep = '1;
                source.metadata.length = 16'd64;
                source.metadata.destination = 8'(p);
                if (active && good_sent[p] < 8) begin
                    source.valid = 1;
                    source.beat.last = good_sent[p] == 7;
                end else if (p == 0 && (&held_final) && (abort_sent < 8 ||
                    (abort_sent == 8 && abort_cell_written))) begin
                    source.valid = 1;
                    source.beat.last = abort_sent == 8;
                    source.metadata.length = 16'd128;
                end else if (p == 1 && mark[0])
                    source.valid = 1;
            end
            always @(posedge clk) assume (ingress[p] == source);
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    good_sent[p] <= '0;
                else if (source.valid && ingress_ready[p] && good_sent[p] < 8)
                    good_sent[p] <= good_sent[p] + 1'b1;
            end
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                abort_sent <= '0;
                abort_cell_written <= 0;
            end else begin
                if (ingress[0].valid && ingress_ready[0] && good_sent[0] == 8)
                    abort_sent <= abort_sent + 1'b1;
                if (abort_sent == 8 && ram_write.enable && dut.rx.write_grant.ingress == 0)
                    abort_cell_written <= 1;
            end
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy);
            if (history && rst_n) begin
                c_every_return_lane_accepts_together: cover ((&dut.pooled.pools.cell_present) &&
                    (&dut.pooled.pools.desc_present) && terminal);
                c_admission_with_every_return: cover ((&dut.pooled.pools.cell_present) &&
                    (&dut.pooled.pools.desc_present) && terminal && (|dut.reserve_commit));
            end
        end
    end

    if (CHECK_GROUP == 121) begin : g_zero_unreserved_write_witness
        localparam admission_policy_t WITNESS_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [1:0] startup = 0;

        for (genvar p = 0; p < N_RX; p++) begin : g_source
            logic [1:0] frames;
            logic [4:0] beat;
            ingress_t source;
            wire short_frame = p == 1 && frames == 2;
            always_comb begin
                source = '0;
                if (active && frames < 3) begin
                    source.valid = 1;
                    source.metadata.destination = 8'(p);
                    source.metadata.length = short_frame ? 16'd64 : 16'd192;
                    source.beat.keep = '1;
                    source.beat.last = beat == (short_frame ? 7 : 23);
                end
            end
            always @(posedge clk) assume (ingress[p] == source);
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    frames <= '0;
                    beat <= '0;
                end else if (source.valid && ingress_ready[p]) begin
                    beat <= source.beat.last ? '0 : beat + 1'b1;
                    frames <= frames + 2'(source.beat.last);
                end
            end
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            always @(posedge clk) assume (policy[q] == WITNESS_POLICY);
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy && egress_ready == '0);
            // Five three-cell frames and one one-cell frame reserve all
            // sixteen cells. The final frames still have writes to commit.
            if (history && active)
                c_credited_write_with_u_zero: cover (unreserved == 0 && reserved_free != 0 &&
                    dut.write_offer && dut.write_accept && ram_write.enable &&
                    dut.pooled.pools.cells.free_bits[ram_write.address]);
        end
    end

    if (CHECK_GROUP == 1) begin : g_credit
        int signed expected_held[N_Q];
        int signed expected_u;
        cell_count_t spent[N_Q], released[N_Q];
        always_comb begin
            foreach (spent[q]) begin
                spent[q] = '0;
                released[q] = '0;
                for (int j = 0; j < N_RX; j++)
                    if (dut.reserve_commit[j] && dut.reserve_qid[j] == qid_t'(q))
                        spent[q] += dut.reserve_cells[j];
                for (int p = 0; p < N_TX; p++)
                    if (dut.pooled.tx_present[p] && dut.pooled.tx_qid[p] == qid_t'(q))
                        released[q] += cell_count_t'(1);
                if (dut.cleanup_present && dut.cleanup_done && dut.cleanup_qid == qid_t'(q))
                    released[q] += dut.cleanup_released;
            end
        end
        always @(posedge clk) if (history && rst_n && initialized) begin : conservation
            int signed held_total, grants;
            held_total = 0;
            grants = 0;
            foreach (held[q]) begin
                held_total += int'(held[q]);
                grants += int'(spent[q]);
            end
            a_disjoint_credits: assert (int'(free_cells) == int'(unreserved) + int'(reserved_free));
            a_held_conservation: assert (int'(unreserved) + held_total == N_CELL);
            a_no_grant_overbook: assert (grants <= int'(unreserved));
            a_no_zero_reserved_write: assert (!dut.write_accept || reserved_free != '0);
            if ($past(rst_n && initialized))
                a_merged_u: assert (int'(unreserved) == expected_u);
            c_zero_u_write: cover (unreserved == '0 && dut.write_accept);
            c_grants_and_returns: cover ((|dut.reserve_commit) && (|dut.pooled.tx_present) &&
                                         dut.cleanup_present);
        end
        always @(posedge clk) begin
            int signed total;
            total = int'(unreserved);
            foreach (expected_held[q]) begin
                expected_held[q] <= int'(held[q]) - int'(released[q]) + int'(spent[q]);
                total += int'(released[q]) - int'(spent[q]);
            end
            expected_u <= total;
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_held
            always @(posedge clk) if (history && rst_n && initialized && $past(rst_n && initialized))
                a_merged_held: assert (int'(held[q]) == expected_held[q]);
        end
    end

    if (CHECK_GROUP inside {2, 19}) begin : g_allocate
        wire [N_CELL-1:0] cell_free = dut.pooled.pools.cells.free_bits;
        wire [N_DESC-1:0] desc_free = dut.pooled.pools.descriptors.free_bits;
        always @(posedge clk) if (history && rst_n && initialized) begin : observe_pool
            int rank;
            bit ranks_valid, grants_distinct, cells_owned, descriptors_owned;
            rank = 0;
            ranks_valid = 1;
            grants_distinct = 1;
            cells_owned = 1;
            descriptors_owned = 1;
            a_allocate_old_free: assert (!dut.write_accept || cell_free[dut.write_id]);
            for (int j = 0; j < N_RX; j++) begin
                if (dut.reserve_commit[j]) begin
                    ranks_valid &= decision[j].present && dut.rank_valid[rank] &&
                        desc_free[dut.grant_desc[j]] && dut.grant_desc[j] == dut.rank_id[rank];
                    for (int prior = 0; prior < j; prior++)
                        grants_distinct &= !dut.reserve_commit[prior] ||
                            dut.grant_desc[prior] != dut.grant_desc[j];
                    rank++;
                end
            end
            a_dense_old_free_rank: assert (ranks_valid);
            a_distinct_grant: assert (grants_distinct);
            if (CHECK_GROUP == 2) begin
                for (int p = 0; p <= N_TX; p++) begin
                    if (dut.pooled.pools.cell_present[p])
                        cells_owned &= !cell_free[dut.pooled.pools.return_cell[p]];
                    if (dut.pooled.pools.desc_present[p])
                        descriptors_owned &= !desc_free[dut.pooled.pools.return_desc[p]];
                end
                a_physical_population: assert ($countones(cell_free) == int'(free_cells));
                a_descriptor_population: assert ($countones(desc_free) == int'(free_desc));
                a_return_old_allocated: assert (cells_owned);
                a_return_old_owned: assert (descriptors_owned);
                c_all_returns: cover (&dut.pooled.pools.cell_present);
                c_descriptor_reuse: cover (dut.reserve_commit[0] && dut.grant_desc[0] == witness &&
                                           $past(rst_n && !desc_free[witness]));
            end else begin
                c_dense_full_grant: cover (rank == N_RX);
                c_physical_allocation: cover (dut.write_accept);
            end
        end
    end

    if (CHECK_GROUP == 20) begin : g_pool_selection
        wire [N_CELL-1:0] cell_free = dut.pooled.pools.cells.free_bits;
        wire [N_DESC-1:0] desc_free = dut.pooled.pools.descriptors.free_bits;
        always @(posedge clk) if (history && rst_n && initialized) begin : observe_selection
            bit valid_matches_population, offered_are_free, offered_are_distinct;
            valid_matches_population = 1;
            offered_are_free = 1;
            offered_are_distinct = 1;
            a_allocate_old_physical_cell: assert (!dut.write_accept || cell_free[dut.write_id]);
            for (int rank = 0; rank < N_RX; rank++) begin
                valid_matches_population &= dut.rank_valid[rank] == (rank < $countones(desc_free));
                if (dut.rank_valid[rank]) begin
                    offered_are_free &= desc_free[dut.rank_id[rank]];
                    for (int earlier = 0; earlier < rank; earlier++)
                        offered_are_distinct &= !dut.rank_valid[earlier] || dut.rank_id[rank] != dut.rank_id[earlier];
                end
            end
            a_rank_from_old_population: assert (valid_matches_population);
            a_offered_rank_is_old_free: assert (offered_are_free);
            a_offered_rank_is_distinct: assert (offered_are_distinct);
            c_full_rank_offer: cover (&dut.rank_valid);
            c_physical_allocation: cover (dut.write_accept);
        end
    end

    if (CHECK_GROUP == 3) begin : g_ingress_control
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_FORMAL_LANE dut.rx.g_ingress[p].lane
            always @(posedge clk) if (history && rst_n) begin
                a_capture_capacity: assert (int'(`TM20_FORMAL_LANE.capture_count_q) <= RX_CAPTURE_DEPTH);
                a_stage_capacity: assert (int'(`TM20_FORMAL_LANE.stage_used) <= RX_STAGING_CELLS);
                a_old_capture: assert (!`TM20_FORMAL_LANE.service_pop ||
                                          `TM20_FORMAL_LANE.capture_count_q != 0);
                a_empty_stage_pointers: assert (`TM20_FORMAL_LANE.closed_q != 0 ||
                    `TM20_FORMAL_LANE.stage_head_q == `TM20_FORMAL_LANE.stage_tail_q);
            end
            `undef TM20_FORMAL_LANE
        end
        always @(posedge clk) if (history && rst_n && $past(rst_n))
            a_publication_delay: assert (publication.present == $past(dut.rx.final_record.present));
    end
    `include "ingress_formal_tx.svh"
    `include "ingress_formal_admission.svh"
    `include "ingress_formal_staging.svh"
    `include "ingress_formal_capture.svh"
    `include "ingress_formal_cell_lifetimes.svh"
    `include "ingress_formal_physical_ownership.svh"
endmodule
