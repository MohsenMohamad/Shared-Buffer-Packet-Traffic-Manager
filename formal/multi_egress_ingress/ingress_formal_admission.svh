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
    if (CHECK_GROUP inside {61, 62, 69, 70, 72, 73, 100, 101, 103, 104, 111, 112, 118, 119,
                            123, 124, 127, 128, 129, 130, 134, 135, 137, 138, 154, 155, 159, 160,
                            169, 170, 172, 173, 177, 178, 192, 193, 196, 197, 199, 200}) begin : g_publication_identity_witness
        localparam bit NEIGHBOR = CHECK_GROUP inside {62, 70, 73, 101, 104, 112, 119, 124, 128,
                                                     130, 135, 138, 155, 160, 170, 173, 178, 193, 197, 200};
        localparam bit TWO_CELLS = CHECK_GROUP inside {123, 124, 129, 130, 134, 135, 137, 138,
                                                      154, 155, 159, 160, 169, 172, 173, 177, 178, 192, 196, 199, 200};
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        logic [1:0] startup = 0;
        logic [3:0] sent;
        ingress_t source;
        always_comb begin
            source = '0;
            if (active && sent < (TWO_CELLS ? 9 : 8)) begin
                source.valid = 1;
                source.metadata.length = TWO_CELLS ? (NEIGHBOR ? 16'd72 : 16'd65) : (NEIGHBOR ? 16'd64 : 16'd60);
                source.beat.last = sent == (TWO_CELLS ? 8 : 7);
                source.beat.keep = source.beat.last && !NEIGHBOR ? (TWO_CELLS ? 8'h01 : 8'h0f) : 8'hff;
            end
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2));
            assume (run_enable == rst_n && !dynamic_policy && ingress[0] == source && witness == 0);
            if (CHECK_GROUP inside {172, 173})
                assume (ingress_witness == 0);
            if (CHECK_GROUP inside {177, 178})
                assume (egress_witness == 0);
            if (CHECK_GROUP inside {127, 128})
                assume (link_witness == 0);
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                sent <= '0;
            else if (source.valid && ingress_ready[0])
                sent <= sent + 1'b1;
        end
        for (genvar p = 1; p < N_RX; p++) begin : g_idle_lane
            always @(posedge clk) assume (ingress[p] == '0);
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_static_queue
            always @(posedge clk) assume (policy[q] == STATIC_POLICY);
        end
    end

    // Match physical endpoint events before using them in an ownership proof.
    if (CHECK_GROUP inside {99, 100, 101}) begin : g_descriptor_events
        wire [N_RX-1:0] publication_handoffs, cleanup_handoffs;
        for (genvar rank = 0; rank < N_RX; rank++) begin : g_rank
            int consumed_before;
            always_comb begin
                consumed_before = 0;
                for (int prior = 0; prior < rank; prior++)
                    consumed_before += int'(dut.reserve_commit[prior]);
            end
            always @(posedge clk) if (history && rst_n) begin
                a_grant_uses_pre_edge_rank: assert (!dut.reserve_commit[rank] ||
                    dut.grant_desc[rank] == dut.rank_id[consumed_before]);
                a_ordered_rank_enters_descriptor_pool: assert (
                    dut.pooled.pools.descriptors.reserve_commit[rank] == dut.reserve_commit[rank]);
            end
        end

        for (genvar p = 0; p < N_RX; p++) begin : g_ingress
            `define TM20_DESCRIPTOR_LANE dut.rx.g_ingress[p].lane
            wire [N_RX-1:0] grants;
            wire grants_owner = `TM20_DESCRIPTOR_LANE.owner_insert;
            assign publication_handoffs[p] = `TM20_DESCRIPTOR_LANE.publish_done;
            assign cleanup_handoffs[p] = `TM20_DESCRIPTOR_LANE.cleanup_done;
            for (genvar rank = 0; rank < N_RX; rank++) begin : g_rank
                assign grants[rank] = dut.reserve_commit[rank] && decision[rank].ingress == rx_id_t'(p);
                always @(posedge clk) if (history && rst_n)
                    a_grant_descriptor_reaches_its_ingress: assert (!grants[rank] ||
                        (grants_owner && `TM20_DESCRIPTOR_LANE.granted_owner.desc == dut.grant_desc[rank]));
            end
            always @(posedge clk) if (history && rst_n) begin
                a_ingress_owner_has_one_rank: assert ($onehot0(grants) && grants_owner == (|grants));
                a_publication_consumes_correct_pending_slot: assert (!publication_handoffs[p] ||
                    (publication.metadata.source == rx_id_t'(p) &&
                     `TM20_DESCRIPTOR_LANE.publish_slot == dut.rx.publication_slot_q));
                a_cleanup_consumes_correct_pending_slot: assert (!cleanup_handoffs[p] ||
                    (pending[p] && dut.cleanup_desc == `TM20_DESCRIPTOR_LANE.cleanup_q.owner.desc));
            end
            if (CHECK_GROUP == 101 && p == 0) begin : g_legal_neighbor
                always @(posedge clk) if (history && rst_n)
                    c_legal_descriptor_reaches_ingress: cover (grants[0] && grants_owner &&
                        decision[0].metadata.length == 16'd64 &&
                        `TM20_DESCRIPTOR_LANE.granted_owner.desc == dut.grant_desc[0]);
            end
            `undef TM20_DESCRIPTOR_LANE
        end

        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            wire queue_dispatch_t removed = dut.pooled.system.scheduler.queues.dispatched[p];
            wire queue_binding_t bound = dut.pooled.system.binding[p];
            always @(posedge clk) if (history && rst_n) begin
                a_queue_pop_is_same_edge_frame_binding: assert (removed.present == bound.present &&
                    (!removed.present || {removed.desc, removed.qid} == {bound.desc, bound.qid}));
                a_binding_installs_one_scheduler_slot: assert (
                    $countones(dut.pooled.system.binding_write[p]) == int'(bound.present));
                a_final_tx_reaches_descriptor_pool_on_its_lane: assert (
                    dut.pooled.pools.descriptors.return_present[p] == (dut.pooled.tx_present[p] && dut.pooled.tx_final[p]) &&
                    (!dut.pooled.pools.descriptors.return_present[p] ||
                     dut.pooled.pools.descriptors.return_desc[p] == dut.pooled.tx_desc[p]));
            end
        end

        always @(posedge clk) if (history && rst_n) begin
            a_publication_is_one_queue_transfer: assert (
                $countones(publication_handoffs) == int'(publication.present) &&
                dut.pooled.system.scheduler.queues.published == publication);
            a_terminal_cleanup_reaches_descriptor_pool: assert (
                $countones(cleanup_handoffs) == int'(dut.cleanup_present && dut.cleanup_done) &&
                dut.pooled.pools.descriptors.return_present[N_TX] == (dut.cleanup_present && dut.cleanup_done) &&
                (!dut.pooled.pools.descriptors.return_present[N_TX] ||
                 dut.pooled.pools.descriptors.return_desc[N_TX] == dut.cleanup_desc));
        end
    end

    if (CHECK_GROUP inside {60, 61, 62, 102, 103, 104, 110, 111, 112}) begin : g_ingress_descriptor_handoff
        localparam int SLOT_WIDTH = $clog2(RX_DISPOSITION_DEPTH);
        wire [SLOT_WIDTH-1:0] slot = SLOT_WIDTH'(witness);
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_OWNER_LANE dut.rx.g_ingress[p].lane
            wire [SLOT_WIDTH-1:0] distance = slot - `TM20_OWNER_LANE.status_head_q;
            wire physical_live = int'(distance) < int'(`TM20_OWNER_LANE.status_count_q) &&
                !`TM20_OWNER_LANE.status_ready_q[slot];
            wire tail = slot == `TM20_OWNER_LANE.status_tail_q;
            wire insert = `TM20_OWNER_LANE.owner_insert && tail;
            wire marked = mark[p] && `TM20_OWNER_LANE.abort_slot == slot;
            wire published = `TM20_OWNER_LANE.publish_done && `TM20_OWNER_LANE.publish_slot == slot;
            wire cleanup_live = pending[p] && `TM20_OWNER_LANE.cleanup_q.slot == slot;
            wire cleanup_finished = `TM20_OWNER_LANE.cleanup_done && cleanup_live;
            wire receiving_live = `TM20_OWNER_LANE.receiving_live && `TM20_OWNER_LANE.receiving_slot_q == slot;
            wire staged_write = `TM20_OWNER_LANE.write_take && `TM20_OWNER_LANE.staged_head.slot == slot;
            wire publication_pending = dut.rx.publication_valid_q &&
                dut.rx.publication_q.metadata.source == rx_id_t'(p) && dut.rx.publication_slot_q == slot;
            logic tracked_live, tracked_abort, retired;
            desc_id_t descriptor;
            wire slot_matches_owner = tracked_live == physical_live &&
                (!tracked_live || `TM20_OWNER_LANE.owner[slot].desc == descriptor);
            wire cleanup_matches_owner = tracked_abort == cleanup_live &&
                (!cleanup_live || (tracked_live && `TM20_OWNER_LANE.cleanup_q.owner.desc == descriptor));
            wire mark_matches_owner = !marked || insert ||
                (tracked_live && !tracked_abort && abort_desc[p] == descriptor);
            wire publication_matches_owner = !publication_pending ||
                (tracked_live && !tracked_abort && dut.rx.publication_q.desc == descriptor);
            wire completion_matches_owner = !cleanup_finished || dut.cleanup_desc == descriptor;
            wire distinct_slot_transfers = !(insert && tracked_live) && !(published && cleanup_finished);

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tracked_live <= 0;
                    tracked_abort <= 0;
                    retired <= 0;
                    descriptor <= '0;
                end else begin
                    if (published || cleanup_finished) begin
                        tracked_live <= 0;
                        retired <= 1;
                    end
                    if (insert) begin
                        tracked_live <= 1;
                        descriptor <= `TM20_OWNER_LANE.granted_owner.desc;
                    end
                    if (cleanup_finished)
                        tracked_abort <= 0;
                    if (marked)
                        tracked_abort <= 1;
                end
            end

            always @(posedge clk) if (history && rst_n && !(CHECK_GROUP inside {102, 110, 111, 112})) begin
                a_status_count_in_range: assert (int'(`TM20_OWNER_LANE.status_count_q) <= RX_DISPOSITION_DEPTH);
                a_status_count_locates_tail: assert (
                    SLOT_WIDTH'(`TM20_OWNER_LANE.status_tail_q - `TM20_OWNER_LANE.status_head_q) ==
                    SLOT_WIDTH'(`TM20_OWNER_LANE.status_count_q));
                a_grant_creates_live_status_owner: assert (tracked_live == physical_live);
                a_live_status_descriptor: assert (!tracked_live || `TM20_OWNER_LANE.owner[slot].desc == descriptor);
                a_cleanup_holds_receive_boundary: assert (!pending[p] || !`TM20_OWNER_LANE.receiving_live);
                a_cleanup_no_replacement_mark: assert (!(pending[p] && mark[p]));
                a_abort_holds_live_status_owner: assert (cleanup_matches_owner);
                a_mark_transfers_current_owner: assert (mark_matches_owner);
                a_receive_or_stage_uses_unready_owner: assert (!(receiving_live || staged_write) ||
                    (tracked_live && !tracked_abort));
                a_publication_transfers_old_owner: assert (publication_matches_owner);
                a_cleanup_returns_old_owner: assert (completion_matches_owner);
                a_no_owner_slot_collision: assert (distinct_slot_transfers);
                if (CHECK_GROUP == 60) begin
                    c_status_slot_reuse: cover (retired && insert);
                    c_same_grant_abort: cover (insert && marked);
                    c_cleanup_release: cover (cleanup_finished);
                end
                if (CHECK_GROUP == 60 || (CHECK_GROUP inside {61, 62} && p == 0))
                    c_publication_handoff: cover (published);
            end

            if (CHECK_GROUP inside {102, 103, 104}) begin : g_owner_transfer
                wire actual_publication = publication.present && publication.metadata.source == rx_id_t'(p) &&
                    dut.rx.publication_slot_q == slot;
                always @(posedge clk) if (history && rst_n) begin
                    a_queue_publication_clears_its_live_rx_slot: assert (published == actual_publication);
                    if (CHECK_GROUP == 104 && p == 0)
                        c_same_slot_publication: cover (actual_publication && published && publication.metadata.length == 64);
                end

                if (CHECK_GROUP == 102) begin : g_symbolic_descriptor
                    wire desc_id_t tracked_id = desc_id_t'(link_witness);
                    wire slot_has_id = `TM20_OWNER_LANE.owner[slot].desc == tracked_id;
                    wire rx_owner = physical_live && !cleanup_live && slot_has_id;
                    wire cleanup_owner = cleanup_live && `TM20_OWNER_LANE.cleanup_q.owner.desc == tracked_id;
                    wire installed = insert && `TM20_OWNER_LANE.granted_owner.desc == tracked_id;
                    wire aborts = marked && abort_desc[p] == tracked_id;
                    wire queues = actual_publication && publication.desc == tracked_id;
                    wire returns = cleanup_finished && dut.cleanup_desc == tracked_id;

                    always @(posedge clk) if (history && rst_n) begin
                        // Group 60 proves these per-slot facts for the same
                        // traffic and scheduling, before composing the roles.
                        assume (slot_matches_owner && cleanup_matches_owner && mark_matches_owner &&
                            publication_matches_owner && completion_matches_owner && distinct_slot_transfers);
                        a_mark_uses_old_or_new_rx_descriptor: assert (!aborts || rx_owner || installed);
                        a_publication_uses_old_rx_descriptor: assert (!queues || rx_owner);
                        a_return_uses_old_cleanup_descriptor: assert (!returns || cleanup_owner);
                        if ($past(rst_n)) begin
                            a_rx_transfer_preserves_descriptor_membership: assert (
                                rx_owner == $past((rx_owner || installed) && !(aborts || queues)));
                            a_cleanup_transfer_preserves_descriptor_membership: assert (
                                cleanup_owner == $past((cleanup_owner || aborts) && !returns));
                        end else
                            a_reset_clears_both_ingress_owner_roles: assert (!rx_owner && !cleanup_owner);
                    end
                end
            end

            if (CHECK_GROUP inside {110, 111, 112}) begin : g_reservation_record
                qid_t expected_qid, current_qid;
                cell_count_t expected_cells, current_cells;
                wire receive_owner_t owner = `TM20_OWNER_LANE.owner[slot];
                wire receive_owner_t cleanup = `TM20_OWNER_LANE.cleanup_q.owner;
                always_comb begin
                    current_qid = '0;
                    current_cells = '0;
                    for (int rank = 0; rank < N_RX; rank++) begin
                        if (dut.reserve_commit[rank] && decision[rank].ingress == rx_id_t'(p)) begin
                            current_qid |= dut.reserve_qid[rank];
                            current_cells |= dut.reserve_cells[rank];
                        end
                    end
                end
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        expected_qid <= '0;
                        expected_cells <= '0;
                    end else if (insert) begin
                        expected_qid <= current_qid;
                        expected_cells <= current_cells;
                    end
                end
                always @(posedge clk) if (history && rst_n) begin
                    a_publication_retains_reserved_queue_and_cells: assert (!published ||
                        ({publication.qid, publication.metadata.cells} == {expected_qid, expected_cells}));
                    if (CHECK_GROUP == 110) begin
                        // The per-slot lifetime and the grant length have
                        // already been proved in groups 60 and 53.
                        assume (slot_matches_owner && cleanup_matches_owner && mark_matches_owner &&
                            publication_matches_owner && distinct_slot_transfers);
                        assume (!staged_write || (tracked_live && !tracked_abort));
                        assume (!insert || legal_published_shape(int'(`TM20_OWNER_LANE.head.metadata.length),
                            `TM20_OWNER_LANE.granted_owner.cells));
                        a_grant_installs_reserved_queue_and_cells: assert (!insert ||
                            {`TM20_OWNER_LANE.granted_owner.qid, `TM20_OWNER_LANE.granted_owner.cells} ==
                            {current_qid, current_cells});
                        a_live_slot_keeps_positive_reservation: assert (!physical_live ||
                            (expected_cells != 0 && {owner.qid, owner.cells} == {expected_qid, expected_cells}));
                        a_cleanup_keeps_same_reservation: assert (!cleanup_live ||
                            {cleanup.qid, cleanup.cells} == {expected_qid, expected_cells});
                        a_terminal_releases_positive_reservation: assert (!cleanup_finished ||
                            (dut.cleanup_released != 0 && {dut.cleanup_qid, dut.cleanup_released} ==
                            {expected_qid, expected_cells}));
                    end
                    if (CHECK_GROUP == 112 && p == 0)
                        c_publication_delivers_reserved_queue_and_cells: cover (published &&
                            publication.metadata.length == 64 && expected_cells == 1 && publication.qid == expected_qid);
                end
            end
            `undef TM20_OWNER_LANE
        end
    end

    if (CHECK_GROUP inside {105, 106, 108, 109, 187, 188, 189}) begin : g_descriptor_partition_step
        localparam bit FRESHNESS_ONLY = CHECK_GROUP inside {106, 188};
        localparam bit COUNT_PROJECTION = CHECK_GROUP inside {187, 189};
        localparam bit PRIMARY_STEP = CHECK_GROUP == 187;
        localparam bit RESET_ONLY = CHECK_GROUP == 189;
        wire old_edge = !PRIMARY_STEP || !history;
        wire [N_DESC-1:0] bitmap = dut.pooled.pools.descriptors.free_bits;
        wire old_free = bitmap[witness];
        // The primary bit and count partition already proves the exact
        // rank interpretation given the old population equality. Import
        // the resulting ranks only on the distinguished old edge.
        wire old_count_matches_bitmap = COUNT_PROJECTION || int'(dut.pool_free_desc) == $countones(bitmap);
        wire appended = publication.present && publication.desc == witness;
        logic queued;
        tx_id_t queue_egress;
        logic [N_RX-1:0] allocated, cleanup_owner, cleanup_retire;
        logic [N_RX-1:0][RX_DISPOSITION_DEPTH-1:0] receive_owner;
        logic [N_TX-1:0] dispatched, tx_active, tx_successor, tx_retire;
        wire old_partition = int'(old_free) + int'(queued) + $countones(receive_owner) +
            $countones(cleanup_owner) + $countones(tx_active) + $countones(tx_successor) == 1;

        for (genvar rank = 0; rank < N_RX; rank++) begin : g_commit
            assign allocated[rank] = dut.reserve_commit[rank] && dut.grant_desc[rank] == witness;
        end

        for (genvar p = 0; p < N_RX; p++) begin : g_rx
            `define TM20_PARTITION_LANE dut.rx.g_ingress[p].lane
            wire cleanup_done = `TM20_PARTITION_LANE.cleanup_done;
            wire cleanup_mark = mark[p] && abort_desc[p] == witness;
            assign cleanup_owner[p] = pending[p] && `TM20_PARTITION_LANE.cleanup_q.owner.desc == witness;
            assign cleanup_retire[p] = cleanup_done && dut.cleanup_desc == witness;

            for (genvar s = 0; s < RX_DISPOSITION_DEPTH; s++) begin : g_slot
                wire status_slot_t slot = status_slot_t'(s);
                wire status_slot_t distance = slot - `TM20_PARTITION_LANE.status_head_q;
                wire live = int'(distance) < int'(`TM20_PARTITION_LANE.status_count_q) &&
                    !`TM20_PARTITION_LANE.status_ready_q[s];
                wire old_cleanup = pending[p] && `TM20_PARTITION_LANE.cleanup_q.slot == slot;
                wire aborts = cleanup_mark && `TM20_PARTITION_LANE.abort_slot == slot;
                wire publishes = appended && publication.metadata.source == rx_id_t'(p) &&
                    dut.rx.publication_slot_q == slot;
                wire installs = `TM20_PARTITION_LANE.owner_insert && `TM20_PARTITION_LANE.status_tail_q == slot &&
                    `TM20_PARTITION_LANE.granted_owner.desc == witness;
                assign receive_owner[p][s] = live && !old_cleanup && `TM20_PARTITION_LANE.owner[s].desc == witness;

                always @(posedge clk) if ((history || PRIMARY_STEP) && rst_n && !RESET_ONLY) begin
                    // RX transfer over an arbitrary slot and descriptor (102).
                    assume (!publishes || receive_owner[p][s]);
                    if (!FRESHNESS_ONLY) begin
                        assume (!aborts || receive_owner[p][s] || installs);
                        if (history && $past(rst_n))
                            assume (receive_owner[p][s] ==
                                $past((receive_owner[p][s] || installs) && !(aborts || publishes)));
                        // A first-beat mark inserts at the tail. An in-progress
                        // mark uses the receiver slot. The proved slot/receive
                        // invariants (60 and 10) separate both from publication.
                        assume (!(publishes && aborts));
                    end
                end
            end

            always @(posedge clk) if ((history || PRIMARY_STEP) && rst_n && !FRESHNESS_ONLY && !RESET_ONLY) begin
                // RX cleanup membership (102), summed over the one pending slot.
                assume (!cleanup_retire[p] || cleanup_owner[p]);
                if (history && $past(rst_n))
                    assume (cleanup_owner[p] == $past((cleanup_owner[p] || cleanup_mark) && !cleanup_retire[p]));
            end
            `undef TM20_PARTITION_LANE
        end

        for (genvar p = 0; p < N_TX; p++) begin : g_tx
            wire queue_binding_t binding = dut.pooled.system.binding[p];
            wire queue_binding_t current_frame = dut.pooled.system.active_owner[p];
            wire queue_binding_t next_frame = dut.pooled.system.next_owner[p];
            wire terminal = egress[p].valid && egress_ready[p] && egress[p].beat.last;
            assign dispatched[p] = binding.present && binding.desc == witness;
            assign tx_active[p] = current_frame.present && current_frame.desc == witness;
            assign tx_successor[p] = next_frame.present && next_frame.desc == witness;
            assign tx_retire[p] = dut.pooled.pools.desc_present[p] && dut.pooled.pools.return_desc[p] == witness;
            always @(posedge clk) if ((history || PRIMARY_STEP) && rst_n && !FRESHNESS_ONLY && !RESET_ONLY) begin
                // The ordered queue theorem applies to a prefix whose
                // publications have been shown fresh along that prefix.
                if (old_edge) begin
                    assume (!dispatched[p] || (queued && queue_egress == tx_id_t'(p)));
                    // Ordered frame-role handoff (49) and terminal attribution (68).
                    assume (tx_retire[p] == (terminal && tx_active[p]));
                    assume (!binding.present || !next_frame.present);
                end
                if (history && $past(rst_n)) begin
                    assume (tx_active[p] == $past(terminal ? tx_successor[p] || dispatched[p] :
                        tx_active[p] || (!current_frame.present && dispatched[p])));
                    assume (tx_successor[p] == $past(!terminal &&
                        (tx_successor[p] || (current_frame.present && dispatched[p]))));
                end
            end
        end

        if (CHECK_GROUP == 109) begin : g_reuse
            logic returned_once;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    returned_once <= 0;
                else if (|cleanup_retire)
                    returned_once <= 1;
            end
            always @(posedge clk) if ((history || PRIMARY_STEP) && rst_n && !RESET_ONLY)
                c_descriptor_return_then_reuse: cover (returned_once && (|allocated) && old_free);
        end

        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                queued <= 0;
                queue_egress <= '0;
            end else if (appended) begin
                queued <= 1;
                queue_egress <= tx_id_t'(int'(publication.qid) / N_CLASS);
            end else if (|dispatched)
                queued <= 0;
        end

        always @(posedge clk) if ((history || PRIMARY_STEP) && rst_n) begin
            if (RESET_ONLY)
                c_primary_descriptor_empty_after_reset: cover (history && !$past(rst_n) && old_partition && old_free);
            if (FRESHNESS_ONLY) begin
                // This must precede any use of the same edge's queue theorem.
                a_publication_fresh_against_old_queue_and_tx: assert (!appended ||
                    !old_partition || (!queued && !(|tx_active) && !(|tx_successor)));
            end else begin
                // Batch credit (82) and pre-edge rank population/selection (20).
                if (initialized && old_edge && !RESET_ONLY) begin
                    assume ($countones(dut.reserve_commit) <= int'(dut.pool_free_desc));
                    for (int rank = 0; rank < N_RX; rank++) begin
                        if (COUNT_PROJECTION)
                            assume (dut.rank_valid[rank] == (rank < int'(dut.pool_free_desc)));
                        else
                            assume (dut.rank_valid[rank] == (rank < $countones(bitmap)));
                        assume (!dut.rank_valid[rank] || bitmap[dut.rank_id[rank]]);
                        for (int earlier = 0; earlier < rank; earlier++)
                            assume (!(dut.rank_valid[rank] && dut.rank_valid[earlier]) ||
                                dut.rank_id[rank] != dut.rank_id[earlier]);
                    end
                end
                if (PRIMARY_STEP && !history)
                    assume (old_partition);
                if (old_partition && old_count_matches_bitmap && old_edge && !RESET_ONLY) begin
                    a_commit_consumes_one_old_free_generation: assert ($onehot0(allocated) && (!(|allocated) || old_free));
                    a_distinct_old_owned_descriptor_returns: assert (
                        $countones(cleanup_retire) + $countones(tx_retire) <= 1 &&
                        (!((|cleanup_retire) || (|tx_retire)) || !old_free));
                end
                if (history && !PRIMARY_STEP)
                    a_reset_creates_only_free_owner: assert ($past(rst_n) || (old_partition && old_free));
                if (history && !RESET_ONLY && $past(rst_n && old_partition && old_count_matches_bitmap))
                    a_preserve_one_descriptor_owner: assert (old_partition);
            end
        end
    end

    if (CHECK_GROUP == 107) begin : g_descriptor_count_step
        wire [N_DESC-1:0] old_free = dut.pooled.pools.descriptors.free_bits;
        wire [N_TX:0] returning = dut.pooled.pools.descriptors.return_present;
        wire desc_id_t [N_TX:0] returned_id = dut.pooled.pools.descriptors.return_desc;
        wire desc_count_t old_count = dut.pooled.pools.descriptors.free_count;
        wire ready = dut.pooled.pools.descriptors.ready;
        int commits, population, wide_next;
        logic distinct_old_returns;
        always_comb begin
            commits = $countones(dut.pooled.pools.descriptors.reserve_commit);
            population = $countones(old_free);
            wide_next = population - commits + $countones(returning);
            distinct_old_returns = 1;
            for (int p = 0; p <= N_TX; p++) begin
                if (returning[p]) begin
                    distinct_old_returns &= !old_free[returned_id[p]];
                    for (int earlier = 0; earlier < p; earlier++)
                        distinct_old_returns &= !returning[earlier] || returned_id[p] != returned_id[earlier];
                end
            end
        end
        wire legal_pre_edge = int'(old_count) == population && (!ready ||
            (commits <= population && distinct_old_returns));
        always @(posedge clk) if (history && rst_n) begin
            if (legal_pre_edge && ready)
                a_descriptor_delta_fits_integer_range: assert (wide_next >= 0 && wide_next <= N_DESC);
            if (!$past(rst_n))
                a_all_descriptors_free_after_reset: assert (population == N_DESC && int'(old_count) == N_DESC);
            else if ($past(legal_pre_edge))
                a_descriptor_population_is_preserved: assert (population == int'(old_count) &&
                    int'(old_count) == $past(ready ? wide_next : population));
        end
    end

    if (CHECK_GROUP inside {126, 127, 128}) begin : g_rx_held_credit
        wire qid_t queue_id = qid_t'(link_witness);
        wire status_slot_t slot = status_slot_t'(witness);
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_RX_HELD_LANE dut.rx.g_ingress[p].lane
            wire status_slot_t distance = slot - `TM20_RX_HELD_LANE.status_head_q;
            wire live = int'(distance) < int'(`TM20_RX_HELD_LANE.status_count_q) &&
                !`TM20_RX_HELD_LANE.status_ready_q[slot];
            wire install = `TM20_RX_HELD_LANE.owner_insert && `TM20_RX_HELD_LANE.status_tail_q == slot;
            wire publishes = publication.present && publication.metadata.source == rx_id_t'(p) &&
                dut.rx.publication_slot_q == slot;
            wire cleanup_done = `TM20_RX_HELD_LANE.cleanup_done && `TM20_RX_HELD_LANE.cleanup_q.slot == slot;
            wire receive_owner_t grant_owner = `TM20_RX_HELD_LANE.granted_owner;
            wire receive_owner_t owner = `TM20_RX_HELD_LANE.owner[slot];
            int credit, next_credit;
            assign credit = live && owner.qid == queue_id ? int'(owner.cells) : 0;
            assign next_credit = credit + (install && grant_owner.qid == queue_id ? int'(grant_owner.cells) : 0) -
                (publishes && publication.qid == queue_id ? int'(publication.metadata.cells) : 0) -
                (cleanup_done && dut.cleanup_qid == queue_id ? int'(dut.cleanup_released) : 0);

            always @(posedge clk) if (history && rst_n) begin
                if (CHECK_GROUP == 126) begin
                    // Groups 60/102 preserve the live slot until its atomic
                    // transfer. Group 110 checks both transferred fields.
                    assume (!(install && live) && !(publishes && cleanup_done));
                    assume (!publishes || (live &&
                        {publication.qid, publication.metadata.cells} == {owner.qid, owner.cells}));
                    assume (!cleanup_done || (live &&
                        {dut.cleanup_qid, dut.cleanup_released} == {owner.qid, owner.cells}));
                    if ($past(rst_n))
                        assume (live == $past((live || install) && !(publishes || cleanup_done)));
                end
                a_rx_held_credit_transition: assert (credit == ($past(rst_n) ? $past(next_credit) : 0));
                if (CHECK_GROUP == 128 && p == 0)
                    c_rx_keeps_granted_credit: cover (live && credit == 1 && owner.qid == queue_id);
            end
            `undef TM20_RX_HELD_LANE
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
