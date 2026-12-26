    if (CHECK_GROUP == 6) begin : g_prefix
        typedef logic [N_Q-1:0][CELL_COUNT_W-1:0] held_vector_t;

        function automatic bit fits(held_vector_t credit, int old_u, int queue_id, int request);
            int protected_cells, old_excess, new_excess, next_shared;
            int minimum, old_held, new_held;
            minimum = int'(policy[queue_id].minimum);
            old_held = int'(credit[queue_id]);
            new_held = old_held + request;
            if (!dynamic_policy)
                return new_held <= int'(policy[queue_id].limit);
            protected_cells = 0;
            for (int q = 0; q < N_Q; q++)
                if (policy[q].minimum > credit[q])
                    protected_cells += int'(policy[q].minimum) - int'(credit[q]);
            old_excess = old_held > minimum ? old_held - minimum : 0;
            new_excess = new_held > minimum ? new_held - minimum : 0;
            if (new_excess == old_excess)
                return 1;
            next_shared = old_u - protected_cells - (new_excess - old_excess);
            return next_shared >= 0 &&
                   new_excess <= (int'(policy[queue_id].alpha) * next_shared) / 256;
        endfunction

        logic [N_RX-1:0] ordered, header_ok, result_ok, commit_ok, amount_ok, empty_ok;
        int grants;
        bit first_rejected;

        always_comb begin : ordered_prefix
            int cells_left, descriptors_left, prior_position;
            held_vector_t prefix;
            bit absent;
            ordered = '1;
            header_ok = '1;
            result_ok = '1;
            commit_ok = '1;
            amount_ok = '1;
            empty_ok = '1;
            prefix = held;
            cells_left = int'(unreserved);
            descriptors_left = int'(free_desc);
            prior_position = -1;
            grants = 0;
            absent = 0;
            first_rejected = 0;
            for (int j = 0; j < N_RX; j++) begin
                if (decision[j].present) begin
                    ingress_metadata_t header;
                    bit route_valid, length_valid, grant;
                    int qid, cells, position;
                    disposition_code_t reason;
                    header = decision[j].metadata;
                    route_valid = int'(header.destination) < N_TX && int'(header.traffic_class) < N_CLASS;
                    length_valid = int'(header.length) >= MIN_FRAME_BYTES &&
                                   int'(header.length) <= MAX_FRAME_BYTES;
                    qid = int'(header.destination) * N_CLASS + int'(header.traffic_class);
                    cells = (int'(header.length) + 63) / 64;
                    position = (int'(decision[j].ingress) + N_RX - int'(dut.rx.admission.cursor_q)) % N_RX;
                    grant = 0;
                    reason = COMMITTED;
                    if (!route_valid)
                        reason = BAD_ROUTE;
                    else if (!length_valid)
                        reason = BAD_LENGTH;
                    else if (!fits('0, N_CELL, qid, cells))
                        reason = QUEUE_LIMIT;
                    else if (descriptors_left == 0)
                        reason = NO_DESCRIPTOR;
                    else if (cells_left < cells)
                        reason = NO_CELLS;
                    else if (!fits(prefix, cells_left, qid, cells))
                        reason = QUEUE_LIMIT;
                    else
                        grant = 1;

                    ordered[j] = !absent && position > prior_position;
                    header_ok[j] = decision[j].route_valid == route_valid &&
                        (!route_valid || int'(decision[j].qid) == qid) &&
                        (!route_valid || !length_valid || int'(decision[j].requested) == cells);
                    result_ok[j] = decision[j].result == (grant ? RX_GRANT : RX_REJECT) &&
                                   (grant || decision[j].reason == reason);
                    commit_ok[j] = dut.reserve_commit[j] == grant;
                    if (j == 0)
                        first_rejected = !grant;
                    if (grant) begin
                        amount_ok[j] = int'(dut.reserve_cells[j]) == cells &&
                                                  int'(dut.reserve_qid[j]) == qid &&
                                       dut.grant_desc[j] == dut.rank_id[grants];
                        cells_left -= cells;
                        descriptors_left--;
                        prefix[qid] += cell_count_t'(cells);
                        grants++;
                    end
                    prior_position = position;
                end else begin
                    absent = 1;
                    empty_ok[j] = !dut.reserve_commit[j];
                end
            end
        end
        always @(posedge clk) if (history && active) begin
            a_dense_order: assert (&ordered);
            a_header_validity: assert (&header_ok);
            a_drop_result: assert (&result_ok);
            a_prefix_commit: assert (&commit_ok);
            a_prefix_amount: assert (&amount_ok);
            a_empty_decision: assert (&empty_ok);
            c_rejection_hole: cover (first_rejected && grants != 0);
            c_full_prefix: cover (grants == N_RX);
        end
        always @(posedge clk) if (history && active && $past(active)) begin
            a_admission_cursor: assert (dut.rx.admission.cursor_q ==
                ($past(decision[0].present) ? $past(decision[0].ingress) + rx_id_t'(1) :
                                              $past(dut.rx.admission.cursor_q)));
        end
    end

    if (CHECK_GROUP == 7) begin : g_descriptor_lifetime
        typedef enum logic [2:0] {FREE_ID, RECEIVING, QUEUED, BOUND, ABORTING} owner_phase_t;
        owner_phase_t phase, phase_next;
        rx_id_t grant_port;
        logic old_grant, mark_owner, publish_owner, bind_owner, abort_release, tx_release;
        logic [N_RX-1:0] actual_owner_write;

        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            assign actual_owner_write[p] = dut.rx.g_ingress[p].lane.owner_insert &&
                                          dut.rx.g_ingress[p].lane.granted_owner.desc == witness;
        end

        always_comb begin
            old_grant = 0;
            grant_port = '0;
            mark_owner = 0;
            bind_owner = 0;
            tx_release = 0;
            publish_owner = dut.pooled.system.scheduler.queues.published.present &&
                            dut.pooled.system.scheduler.queues.published.desc == witness;
            abort_release = dut.cleanup_present && dut.cleanup_done && dut.cleanup_desc == witness;
            for (int j = 0; j < N_RX; j++) begin
                if (dut.reserve_commit[j] && dut.grant_desc[j] == witness) begin
                    old_grant = 1;
                    grant_port = decision[j].ingress;
                end
            end
            for (int p = 0; p < N_RX; p++)
                mark_owner |= mark[p] && abort_desc[p] == witness;
            for (int p = 0; p < N_TX; p++) begin
                bind_owner |= dut.pooled.system.scheduler.queues.dispatched[p].present &&
                              dut.pooled.system.scheduler.queues.dispatched[p].desc == witness;
                tx_release |= dut.pooled.tx_present[p] && dut.pooled.tx_final[p] &&
                              dut.pooled.tx_desc[p] == witness;
            end
            phase_next = phase;
            if (old_grant) phase_next = RECEIVING;
            if (mark_owner) phase_next = ABORTING;
            if (publish_owner) phase_next = QUEUED;
            if (bind_owner) phase_next = BOUND;
            if (abort_release || tx_release) phase_next = FREE_ID;
        end

        logic seen_release;
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                phase <= FREE_ID;
                seen_release <= 0;
            end else begin
                phase <= phase_next;
                seen_release <= seen_release || tx_release || abort_release;
            end
        end
        always @(posedge clk) if (history && rst_n && initialized) begin
            a_desc_free_tracks_owner: assert (dut.pooled.pools.descriptors.free_bits[witness] == (phase == FREE_ID));
            a_desc_grant_old_free: assert (!old_grant || phase == FREE_ID);
            a_desc_physical_owner: assert (actual_owner_write == (N_RX'(old_grant) << grant_port));
            a_desc_abort_owner: assert (!mark_owner || phase == RECEIVING || old_grant);
            a_desc_publish_owner: assert (!publish_owner || (phase == RECEIVING && !mark_owner));
            a_desc_queue_owner: assert (!bind_owner || phase == QUEUED);
            a_desc_abort_release: assert (!abort_release || phase == ABORTING);
            a_desc_tx_release: assert (!tx_release || phase == BOUND);
            a_desc_no_duplicate_release: assert (!(abort_release && tx_release));
            c_desc_reuse: cover (seen_release && old_grant);
            c_desc_abort_turnover: cover (seen_release && abort_release);
        end
    end
    if (CHECK_GROUP == 30) begin : g_protected_minimum_bound
        for (genvar node = 1; node < N_Q; node++) begin : g_subtree
            localparam int LEVEL = $clog2(node + 1) - 1;
            localparam int QUEUE_COUNT = N_Q >> LEVEL;
            localparam int FIRST_QUEUE = (node - (1 << LEVEL)) * QUEUE_COUNT;
            int unsigned total_minimum;
            always_comb begin
                total_minimum = 0;
                for (int q = FIRST_QUEUE; q < FIRST_QUEUE + QUEUE_COUNT; q++)
                    total_minimum += int'(policy[q].minimum);
            end
            always @(posedge clk) if (history && rst_n) begin
                a_tree_sums_only_subtree_queues: assert (
                    int'(dut.rx.admission.minimum_tree[node]) == total_minimum);
                a_legal_subtree_total_fits_capacity: assert (total_minimum <= N_CELL);
                if (node == 1) begin
                    if ($past(rst_n && !active))
                        a_stopped_policy_samples_empty_shared: assert (dut.rx.admission.empty_shared_q ==
                            cell_count_t'(N_CELL - $past(total_minimum)));
                    c_maximum_legal_protection: cover (active && total_minimum == N_CELL);
                end
            end
        end
    end
