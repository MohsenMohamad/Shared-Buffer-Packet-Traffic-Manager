module ingress_admission_prefix_formal #(
    parameter int CHECK_GROUP = 54,
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`undef TM_MULTI_ANSI_TYPES
`include "tm_ingress_types.svh"
)(
    input logic clk, rst_n, active, dynamic_policy,
    input cell_count_t unreserved,
    input desc_count_t free_desc,
    input cell_count_t [N_Q-1:0] held,
    input admission_policy_t [N_Q-1:0] policy,
    input header_candidate_t [N_RX-1:0] candidate,
    input logic [N_RX-1:0] mask_witness,
    input rx_id_t port_witness,
    input qid_t queue_witness,
    input logic [CELL_COUNT_W+13:0] allowance_witness, debit_witness,
    input logic [CELL_COUNT_W:0] excess_witness
);
    import tm_multi_fixed::*;
    localparam bit CHECK_RESOLVED = CHECK_GROUP inside {82, 83, 84};
    localparam bit CHECK_DYNAMIC_COST = CHECK_GROUP inside {85, 86, 87};
    localparam bit CHECK_OPERAND_PROJECTION = CHECK_GROUP inside {146, 149, 150};
    localparam bit CHECK_SELECTED_TABLE = CHECK_GROUP inside {147, 151, 152};
    localparam bit CHECK_TABLE_PROJECTION = CHECK_OPERAND_PROJECTION || CHECK_SELECTED_TABLE;
    localparam bit CHECK_SHARED_PROJECTION = CHECK_GROUP inside {156, 161, 162};
    localparam bit CHECK_EMPTY_FLOOR = CHECK_GROUP inside {164, 167, 168};
    localparam bit CHECK_LIVE_ARITHMETIC = CHECK_GROUP inside {175, 176, 180, 181};
    localparam bit CHECK_SCALAR_TABLE = CHECK_GROUP inside {85, 91} || CHECK_TABLE_PROJECTION || CHECK_SHARED_PROJECTION || CHECK_EMPTY_FLOOR || CHECK_LIVE_ARITHMETIC;
    typedef logic [N_Q-1:0][CELL_COUNT_W-1:0] credit_t;
    admission_decision_t [N_RX-1:0] decision, expected;
    logic [N_RX-1:0] reserve_commit, expected_commit;
    cell_count_t [N_RX-1:0] reserve_cells, expected_cells;
    qid_t [N_RX-1:0] reserve_qid, expected_qid;
    rx_id_t cursor;
    logic history = 0;
    int services;

    tm_ingress_admission #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .active, .dynamic_policy, .unreserved, .free_desc, .held, .policy,
        .candidate, .decision, .reserve_commit, .reserve_cells, .reserve_qid
    );

    function automatic logic fits(credit_t credit, int available, int target, int request);
        int protected_sum, existing_excess, new_excess, shared_left;
        int existing, minimum;
        logic [CELL_COUNT_W+12:0] alpha_times_shared;
        existing = int'(credit[target]);
        minimum = int'(policy[target].minimum);
        if (!dynamic_policy)
            return existing + request <= int'(policy[target].limit);
        protected_sum = 0;
        for (int q = 0; q < N_Q; q++)
            if (int'(policy[q].minimum) > int'(credit[q]))
                protected_sum += int'(policy[q].minimum) - int'(credit[q]);
        existing_excess = existing > minimum ? existing - minimum : 0;
        new_excess = existing + request > minimum ? existing + request - minimum : 0;
        if (new_excess == existing_excess)
            return 1;
        shared_left = available - protected_sum - (new_excess - existing_excess);
        if (shared_left < 0)
            return 0;
        alpha_times_shared = policy[target].alpha * cell_count_t'(shared_left);
        return new_excess <= int'(alpha_times_shared >> 8);
    endfunction

    always_comb begin : ordered_admission
        credit_t provisional;
        int cells_available, descriptors_available;
        provisional = held;
        cells_available = int'(unreserved);
        descriptors_available = int'(free_desc);
        services = 0;
        expected = '0;
        expected_commit = '0;
        expected_cells = '0;
        expected_qid = '0;
        for (int offset = 0; offset < N_RX; offset++) begin
            rx_id_t port;
            ingress_metadata_t header;
            disposition_code_t reason;
            int length, request, target;
            logic has_route, has_length;
            port = cursor + rx_id_t'(offset);
            header = candidate[port].metadata;
            length = int'(header.length);
            has_route = int'(header.destination) < N_TX && int'(header.traffic_class) < N_CLASS;
            has_length = length inside {[MIN_FRAME_BYTES:MAX_FRAME_BYTES]};
            request = has_route && has_length ? (length + 63) / 64 : 0;
            target = has_route ? int'(header.destination) * N_CLASS + int'(header.traffic_class) : 0;
            reason = COMMITTED;
            if (!has_route) reason = BAD_ROUTE;
            else if (!has_length) reason = BAD_LENGTH;
            else if (!fits('0, N_CELL, target, request)) reason = QUEUE_LIMIT;
            else if (descriptors_available == 0) reason = NO_DESCRIPTOR;
            else if (cells_available < request) reason = NO_CELLS;
            else if (!fits(provisional, cells_available, target, request)) reason = QUEUE_LIMIT;

            if (active && candidate[port].eligible &&
                    (reason != COMMITTED || candidate[port].malformed || candidate[port].stage_room)) begin
                expected[services] = '{present: 1, ingress: port, metadata: header,
                    result: reason == COMMITTED ? RX_GRANT : RX_REJECT, reason: reason,
                    route_valid: has_route, qid: qid_t'(target), requested: cell_count_t'(request)};
                if (reason == COMMITTED) begin
                    expected_commit[services] = 1;
                    expected_cells[services] = cell_count_t'(request);
                    expected_qid[services] = qid_t'(target);
                    descriptors_available--;
                    cells_available -= request;
                    provisional[target] += cell_count_t'(request);
                end
                services++;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cursor <= '0;
        else if (services != 0)
            cursor <= expected[0].ingress + rx_id_t'(1);
    end

    always @(posedge clk) begin : legal_boundary
        int total, minima;
        history <= 1;
        if (!history) assume (!rst_n);
        if (!(CHECK_GROUP inside {63, 66}) && !CHECK_RESOLVED && !CHECK_TABLE_PROJECTION && !CHECK_SHARED_PROJECTION && !CHECK_EMPTY_FLOOR && !CHECK_LIVE_ARITHMETIC)
            assume (dynamic_policy == (CHECK_GROUP inside {55, 65} || CHECK_DYNAMIC_COST));
        if (!rst_n) assume (!active);
        else if (active && !CHECK_RESOLVED && !CHECK_SCALAR_TABLE) assume ($stable({dynamic_policy, policy}));
        total = int'(unreserved);
        minima = 0;
        for (int q = 0; q < N_Q; q++) begin
            total += int'(held[q]);
            minima += int'(policy[q].minimum);
            if (!CHECK_RESOLVED && !CHECK_SCALAR_TABLE)
                assume (int'(policy[q].limit) <= N_CELL && int'(policy[q].alpha) <= 4096);
        end
        if (!CHECK_RESOLVED && !CHECK_SCALAR_TABLE)
            assume (total == N_CELL && minima <= N_CELL && int'(free_desc) <= N_DESC);
        if (history && rst_n && !CHECK_RESOLVED && !CHECK_SCALAR_TABLE) begin
            if (active)
                a_empty_shared_credit_matches_prepared_policy: assert (int'(dut.empty_shared_q) == N_CELL - minima);
            if (CHECK_GROUP inside {54, 55}) begin
                a_cursor_tracks_old_first_service: assert (cursor == dut.cursor_q);
                a_ordered_prefix_matches_every_candidate: assert (decision == expected);
                a_old_pool_commits_match_prefix: assert ({reserve_commit, reserve_cells, reserve_qid} ==
                    {expected_commit, expected_cells, expected_qid});
            end
        end
    end

    for (genvar q = 0; q < N_Q; q++) begin : g_policy
        always @(posedge clk) if (history && rst_n && active && !CHECK_RESOLVED && !CHECK_SCALAR_TABLE)
            a_protected_minimum_matches_prepared_policy: assert (
                dut.protected_minimum_q[q] == (dynamic_policy ? policy[q].minimum : '0));
    end

    if (CHECK_RESOLVED) begin : g_resolved_resources
        int demand;
        always_comb begin
            demand = 0;
            for (int rank = 0; rank < N_RX; rank++)
                if (reserve_commit[rank]) demand += int'(reserve_cells[rank]);
        end

        if (CHECK_GROUP == 82) begin : g_mask_selection
            for (genvar start = 0; start < N_RX; start++) begin : g_cursor
                always @(posedge clk) if (history && rst_n && active)
                    a_resolved_mask_unique: assert (dut.cursor_q == rx_id_t'(start) ?
                        $onehot(dut.resolved[start]) : dut.resolved[start] == '0);
            end
            always @(posedge clk) if (history && rst_n && active)
                a_committed_cells_fit_old_credit: assert (demand <= int'(unreserved));
        end

        always @(posedge clk) if (history && rst_n && active) begin
            a_committed_descriptors_fit_old_count: assert ($countones(reserve_commit) <= int'(free_desc));
            c_nonempty_dense_grant: cover ((|reserve_commit) && $countones(reserve_commit) == int'(free_desc));
        end

        if (CHECK_GROUP != 82) begin : g_focused_supply
            always @(posedge clk) begin
                assume (!dynamic_policy && unreserved == cell_count_t'(N_CELL));
                assume (free_desc == desc_count_t'(CHECK_GROUP == 83 ? 1 : 2));
            end
            for (genvar p = 0; p < N_RX; p++) begin : g_source
                always @(posedge clk)
                    assume (candidate[p] == header_candidate_t'{eligible: p < 2, stage_room: 1,
                        metadata: '{length: 16'd64, default: '0}, default: '0});
            end
            for (genvar q = 0; q < N_Q; q++) begin : g_queue
                always @(posedge clk) assume (policy[q] == admission_policy_t'{limit: cell_count_t'(N_CELL),
                    ecn_threshold: cell_count_t'(1), default: '0});
            end
        end
    end

    if (CHECK_DYNAMIC_COST) begin : g_dynamic_cost
        localparam int ALPHA_SCALE = 256;

        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            int unsigned old_excess, minimum, old_held, alpha, empty_excess, empty_shared;
            logic empty_limit;
            always_comb begin
                minimum = int'(dut.header[p].minimum);
                old_held = int'(dut.header[p].old_held);
                alpha = int'(dut.header[p].alpha);
                old_excess = old_held > minimum ? old_held - minimum : 0;
                empty_excess = int'(dut.header[p].cells) > minimum ? int'(dut.header[p].cells) - minimum : 0;
                empty_shared = int'(dut.empty_shared_q);
                empty_limit = empty_excess != 0 && (empty_excess > empty_shared ||
                    empty_excess > (alpha * (empty_shared - empty_excess)) / ALPHA_SCALE);
            end
            if (CHECK_GROUP == 85) begin : g_empty
                always @(posedge clk) if (history && rst_n && active &&
                        dut.header[p].route_valid && dut.header[p].length_valid)
                    a_empty_dynamic_floor: assert (dut.header[p].permanent_limit == empty_limit);
            end

            for (genvar mask = 0; mask < (1 << N_RX); mask++) begin : g_prefix
                if ((mask & (1 << p)) == 0 && (CHECK_GROUP == 85 || (p == 0 && mask == 2))) begin : g_table
                    localparam int CURRENT = mask | (1 << p);
                    int unsigned excess, requested_shared, old_shared;
                    int allowance, debit;
                    logic refuse;
                    disposition_code_t reason;
                    always_comb begin
                        requested_shared = int'(dut.used_shared[CURRENT]);
                        old_shared = int'(dut.shared);
                        excess = old_held + int'(dut.used_on_queue[p][CURRENT]);
                        excess = excess > minimum ? excess - minimum : 0;
                        allowance = int'(dut.g_classify[p].allowance);
                        debit = int'(dut.g_classify[p].g_earlier[mask].g_possible.used_alpha);
                        // Products fit in the widened fields. When the debit
                        // fits, alpha*(S-X) equals alpha*S minus alpha*X.
                        // Divide the remaining integer allowance before comparing.
                        refuse = excess != old_excess && (requested_shared > old_shared ||
                            int'(excess) > (allowance - debit) / ALPHA_SCALE);
                        reason = COMMITTED;
                        if (!dut.header[p].route_valid) reason = BAD_ROUTE;
                        else if (!dut.header[p].length_valid) reason = BAD_LENGTH;
                        else if (empty_limit) reason = QUEUE_LIMIT;
                        else if (int'(free_desc) <= $countones(mask)) reason = NO_DESCRIPTOR;
                        else if (int'(unreserved) < int'(dut.used_cells[CURRENT])) reason = NO_CELLS;
                        else if (refuse) reason = QUEUE_LIMIT;
                    end

                    always @(posedge clk) if (history && rst_n && active) begin
                        a_dynamic_cost_matches_floor: assert (
                            dut.g_classify[p].g_earlier[mask].g_possible.dynamic_limit == refuse);
                        if (CHECK_GROUP == 85) begin
                            a_dynamic_products_preserve_demand: assert (
                                allowance == int'(alpha * old_shared) && debit == int'(alpha * requested_shared));
                            a_dynamic_cost_width: assert (int'(dut.g_classify[p].g_earlier[mask].g_possible.threshold_cost) ==
                                int'(excess) * ALPHA_SCALE + debit);
                            a_dynamic_floor_preserves_rejection_order: assert (dut.scenario_reason[p][mask] == reason);
                        end else
                            c_two_grants_use_dynamic_floor: cover ($countones(reserve_commit) == 2);
                    end
                end
            end
        end

        if (CHECK_GROUP != 85) begin : g_focused_floor
            always @(posedge clk) begin
                assume (unreserved == cell_count_t'(CHECK_GROUP == 86 ? 4 : 5));
                assume (free_desc == desc_count_t'(2));
            end
            for (genvar p = 0; p < N_RX; p++) begin : g_source
                always @(posedge clk)
                    assume (candidate[p] == header_candidate_t'{eligible: p < 2, stage_room: 1,
                        metadata: '{length: 16'd64, default: '0}, default: '0});
            end
            for (genvar q = 0; q < N_Q; q++) begin : g_queue
                always @(posedge clk) begin
                    assume (policy[q] == admission_policy_t'{limit: cell_count_t'(N_CELL),
                        ecn_threshold: cell_count_t'(1), alpha: 13'd256, default: '0});
                    assume (held[q] == cell_count_t'(q == N_Q-1 ?
                        N_CELL - (CHECK_GROUP == 86 ? 4 : 5) : 0));
                end
            end
        end
    end

    if (CHECK_GROUP inside {91, 95, 96}) begin : g_fixed_scalar_table
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            for (genvar mask = 0; mask < (1 << N_RX); mask++) begin : g_prefix
                if ((mask & (1 << p)) == 0) begin : g_table
                    localparam int CURRENT = mask | (1 << p);
                    disposition_code_t expected_reason;
                    always_comb begin
                        int old_held, limit, demand;
                        old_held = int'(dut.header[p].old_held);
                        limit = int'(dut.header[p].limit);
                        demand = int'(dut.used_on_queue[p][CURRENT]);
                        expected_reason = COMMITTED;
                        if (!dut.header[p].route_valid) expected_reason = BAD_ROUTE;
                        else if (!dut.header[p].length_valid) expected_reason = BAD_LENGTH;
                        else if (int'(dut.header[p].cells) > limit) expected_reason = QUEUE_LIMIT;
                        else if (int'(free_desc) <= $countones(mask)) expected_reason = NO_DESCRIPTOR;
                        else if (int'(unreserved) < int'(dut.used_cells[CURRENT])) expected_reason = NO_CELLS;
                        else if (old_held + demand > limit) expected_reason = QUEUE_LIMIT;
                    end
                    always @(posedge clk) if (history && rst_n && active)
                        a_fixed_scalar_rejection_order: assert (dut.scenario_reason[p][mask] == expected_reason);
                end
            end
        end
        if (CHECK_GROUP != 91) begin : g_focused_fixed_limit
            always @(posedge clk) begin
                assume (unreserved == cell_count_t'(N_CELL) && free_desc == desc_count_t'(1));
                if (history && rst_n && active)
                    c_fixed_scalar_neighbor_consumes_credit: cover (reserve_commit[0] && reserve_cells[0] == 1);
            end
            for (genvar p = 0; p < N_RX; p++) begin : g_source
                always @(posedge clk)
                    assume (candidate[p] == (p == 0 ? header_candidate_t'{eligible: 1, stage_room: 1,
                        metadata: '{length: 16'd64, default: '0}, default: '0} : '0));
            end
            for (genvar q = 0; q < N_Q; q++) begin : g_queue
                always @(posedge clk) begin
                    assume (held[q] == 0);
                    assume (policy[q] == admission_policy_t'{limit: cell_count_t'(CHECK_GROUP == 95 ? 1 : 2),
                        ecn_threshold: cell_count_t'(1), default: '0});
                end
            end
        end
    end

    if (CHECK_GROUP inside {63, 64, 65, 66, 67}) begin : g_mask_arithmetic
        typedef struct packed {
            logic route_valid, length_valid;
            qid_t qid;
            cell_count_t cells;
        } request_t;
        request_t [N_RX-1:0] requests;

        always_comb begin
            for (int p = 0; p < N_RX; p++) begin
                ingress_metadata_t metadata;
                int length;
                metadata = candidate[p].metadata;
                length = int'(metadata.length);
                requests[p] = '0;
                requests[p].route_valid = int'(metadata.destination) < N_TX && int'(metadata.traffic_class) < N_CLASS;
                requests[p].length_valid = length inside {[MIN_FRAME_BYTES:MAX_FRAME_BYTES]};
                if (requests[p].route_valid) begin
                    requests[p].qid = qid_t'(int'(metadata.destination) * N_CLASS + int'(metadata.traffic_class));
                    if (requests[p].length_valid)
                        requests[p].cells = cell_count_t'((length + 63) / 64);
                end
            end
        end

        for (genvar mask = 0; mask < (1 << N_RX); mask++) begin : g_mask
            int used_cells, shared_demand;
            credit_t updated;
            logic valid_members;
            always_comb begin
                used_cells = 0;
                shared_demand = 0;
                updated = held;
                valid_members = 1;
                for (int p = 0; p < N_RX; p++) begin
                    if ((mask & (1 << p)) != 0) begin
                        int old_cells, minimum, request, protected_left;
                        old_cells = int'(updated[requests[p].qid]);
                        minimum = dynamic_policy ? int'(policy[requests[p].qid].minimum) : 0;
                        request = int'(requests[p].cells);
                        protected_left = minimum > old_cells ? minimum - old_cells : 0;
                        valid_members &= requests[p].route_valid && requests[p].length_valid;
                        updated[requests[p].qid] += requests[p].cells;
                        used_cells += request;
                        if (request > protected_left)
                            shared_demand += request - protected_left;
                    end
                end
            end
            always @(posedge clk) if (history && rst_n && active && (CHECK_GROUP inside {63, 67})) begin
                a_mask_current_total: assert (int'(dut.used_cells[mask]) == used_cells);
                // Invalid headers cannot be earlier grants. The resolution
                // partition checks that prerequisite on the actual mask.
                a_mask_shared_demand: assert (!valid_members ||
                    int'(dut.used_shared[mask]) == shared_demand);
                if (mask == 1)
                    c_mask_with_demand: cover (valid_members && used_cells != 0);
            end
            for (genvar start = 0; start < N_RX; start++) begin : g_rotation
                always @(posedge clk) if (history && rst_n && active && CHECK_GROUP == 66)
                    a_invalid_member_cannot_resolve: assert (valid_members || !dut.resolved[start][mask]);
            end

            for (genvar p = 0; p < N_RX; p++) begin : g_target
                wire qid_t target = requests[p].qid;
                always @(posedge clk) if (history && rst_n && active && (CHECK_GROUP inside {63, 67}))
                    a_mask_target_total: assert (int'(dut.used_on_queue[p][mask]) ==
                                                  int'(updated[target]) - int'(held[target]));
                if ((mask & (1 << p)) == 0 && (CHECK_GROUP inside {64, 65})) begin : g_hypothetical
                    disposition_code_t reason;
                    always_comb begin
                        reason = COMMITTED;
                        if (!requests[p].route_valid) reason = BAD_ROUTE;
                        else if (!requests[p].length_valid) reason = BAD_LENGTH;
                        else if (!fits('0, N_CELL, int'(target), int'(requests[p].cells))) reason = QUEUE_LIMIT;
                        else if (int'(free_desc) <= $countones(mask)) reason = NO_DESCRIPTOR;
                        else if (int'(unreserved) < used_cells + int'(requests[p].cells)) reason = NO_CELLS;
                        else if (!fits(updated, int'(unreserved) - used_cells, int'(target), int'(requests[p].cells)))
                            reason = QUEUE_LIMIT;
                    end
                    always @(posedge clk) if (history && rst_n && active && valid_members) begin
                        a_mask_rejection_precedence: assert (dut.scenario_reason[p][mask] == reason);
                        a_mask_grants_when_eligible: assert (dut.scenario_grant[p][mask] ==
                            (reason == COMMITTED && candidate[p].eligible &&
                            (candidate[p].stage_room || candidate[p].malformed)));
                    end
                end
            end
        end
    end

    if (CHECK_OPERAND_PROJECTION) begin : g_mask_operand_projection
        qid_t [N_RX-1:0] queue;
        cell_count_t [N_RX-1:0] request;
        logic [N_RX-1:0] valid_route, valid_length;
        for (genvar p = 0; p < N_RX; p++) begin : g_decode
            wire ingress_metadata_t header_fields = candidate[p].metadata;
            always_comb begin
                valid_route[p] = int'(header_fields.destination) < N_TX && int'(header_fields.traffic_class) < N_CLASS;
                valid_length[p] = int'(header_fields.length) inside {[MIN_FRAME_BYTES:MAX_FRAME_BYTES]};
                queue[p] = valid_route[p] ? qid_t'(int'(header_fields.destination) * N_CLASS +
                    int'(header_fields.traffic_class)) : '0;
                request[p] = valid_route[p] && valid_length[p] ? cell_count_t'((int'(header_fields.length) + 63) / 64) : '0;
            end
            always @(posedge clk) if (history && rst_n && active) begin
                a_classification_operands_use_selected_old_queue: assert (
                    {dut.header[p].route_valid, dut.header[p].length_valid, dut.header[p].qid, dut.header[p].cells} ==
                    {valid_route[p], valid_length[p], queue[p], request[p]} &&
                    (!valid_route[p] || (dut.header[p].old_held == held[queue[p]] &&
                      dut.header[p].limit == policy[queue[p]].limit && dut.header[p].alpha == policy[queue[p]].alpha &&
                      dut.header[p].minimum == dut.protected_minimum_q[queue[p]])));
            end
        end
        for (genvar mask = 0; mask < (1 << N_RX); mask++) begin : g_mask
            int total_request;
            always_comb begin
                total_request = 0;
                for (int p = 0; p < N_RX; p++)
                    if ((mask & (1 << p)) != 0)
                        total_request += int'(request[p]);
            end
            always @(posedge clk) if (history && rst_n && active)
                a_total_mask_demand: assert (int'(dut.used_cells[mask]) == total_request);
            for (genvar p = 0; p < N_RX; p++) begin : g_target
                int target_request;
                always_comb begin
                    target_request = 0;
                    for (int earlier = 0; earlier < N_RX; earlier++)
                        if ((mask & (1 << earlier)) != 0 && queue[earlier] == queue[p])
                            target_request += int'(request[earlier]);
                end
                always @(posedge clk) if (history && rst_n && active)
                    a_one_queue_mask_demand: assert (int'(dut.used_on_queue[p][mask]) == target_request);
            end
        end
    end

    if (CHECK_SELECTED_TABLE) begin : g_selected_table_projection
        localparam int MASK_COUNT = 1 << N_RX;
        logic [N_RX-1:0] selected;
        admission_decision_t [N_RX-1:0] ordered_decision;
        logic [N_RX-1:0] ordered_commit;
        cell_count_t [N_RX-1:0] ordered_cells;
        qid_t [N_RX-1:0] ordered_queues;
        always_comb begin
            int serviced;
            selected = '0;
            ordered_decision = '0;
            ordered_commit = '0;
            ordered_cells = '0;
            ordered_queues = '0;
            serviced = 0;
            for (int offset = 0; offset < N_RX; offset++) begin
                rx_id_t port;
                disposition_code_t reason;
                logic grants;
                port = dut.cursor_q + rx_id_t'(offset);
                reason = dut.scenario_reason[port][selected];
                grants = dut.scenario_grant[port][selected];
                if (active && candidate[port].eligible && (grants || reason != COMMITTED)) begin
                    ordered_decision[serviced] = '{present: 1, ingress: port, metadata: candidate[port].metadata,
                        result: grants ? RX_GRANT : RX_REJECT, reason: reason, route_valid: dut.header[port].route_valid,
                        qid: dut.header[port].qid, requested: dut.header[port].cells};
                    if (grants) begin
                        ordered_commit[serviced] = 1;
                        ordered_cells[serviced] = dut.header[port].cells;
                        ordered_queues[serviced] = dut.header[port].qid;
                    end
                    serviced++;
                end
                selected[port] = grants;
            end
        end
        for (genvar start = 0; start < N_RX; start++) begin : g_rotation
            always @(posedge clk) if (history && rst_n && dut.cursor_q == rx_id_t'(start))
                a_resolved_mask_matches_ordered_table: assert (dut.resolved[start] == (MASK_COUNT'(1) << selected));
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_port
            for (genvar mask = 0; mask < MASK_COUNT; mask++) begin : g_mask
                if ((mask & (1 << p)) == 0) begin : g_prefix
                    always @(posedge clk) if (history && rst_n)
                        a_grant_table_applies_reason_and_lane_eligibility: assert (
                            dut.scenario_grant[p][mask] == (dut.scenario_reason[p][mask] == COMMITTED &&
                            candidate[p].eligible && (candidate[p].stage_room || candidate[p].malformed)));
                end
            end
        end
        always @(posedge clk) if (history && rst_n) begin
            a_dense_grants_and_decisions_follow_selected_table: assert (
                {decision, reserve_commit, reserve_cells, reserve_qid} ==
                {ordered_decision, ordered_commit, ordered_cells, ordered_queues});
            if (!$past(rst_n))
                a_reset_clears_order_cursor: assert (dut.cursor_q == 0);
            else
                a_cursor_follows_first_ordered_decision: assert (dut.cursor_q == ($past(ordered_decision[0].present) ?
                    $past(ordered_decision[0].ingress) + rx_id_t'(1) : $past(dut.cursor_q)));
        end
    end

    if (CHECK_GROUP inside {149, 150, 151, 152}) begin : g_projection_fixture
        localparam logic [15:0] LENGTH = CHECK_GROUP inside {149, 151} ? 16'd65 : 16'd64;
        for (genvar p = 0; p < N_RX; p++) begin : g_source
            always @(posedge clk)
                assume (candidate[p] == (p == 0 ? header_candidate_t'{eligible: 1, stage_room: 1,
                    metadata: '{length: LENGTH, default: '0}, default: '0} : '0));
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            always @(posedge clk)
                assume (held[q] == 0 && policy[q] == admission_policy_t'{limit: cell_count_t'(N_CELL), default: '0});
        end
        always @(posedge clk) begin
            assume (!dynamic_policy && unreserved == cell_count_t'(N_CELL) && free_desc == desc_count_t'(1));
            if (history && rst_n && active && (CHECK_GROUP inside {150, 152}))
                c_legal_one_cell_selected_in_own_queue: cover (reserve_commit[0] && reserve_cells[0] == 1 &&
                    reserve_qid[0] == 0 && dut.used_on_queue[0][1] == 1);
        end
    end

    if (CHECK_SHARED_PROJECTION) begin : g_protected_prefix_step
        localparam int MASK_COUNT = 1 << N_RX;
        logic [N_RX-1:0][MASK_COUNT-1:0] no_new_shared;
        for (genvar p = 0; p < N_RX; p++) begin : g_port
            for (genvar mask = 0; mask < MASK_COUNT; mask++) begin : g_mask
                if ((mask & (1 << p)) == 0) begin : g_excludes_port
                    assign no_new_shared[p][mask] = dut.g_classify[p].g_earlier[mask].g_possible.x_zero;
                end else begin : g_includes_port
                    assign no_new_shared[p][mask] = 0;
                end
            end
        end
        typedef logic [CELL_COUNT_W:0] wide_count_t;
        wire [N_RX-1:0] with_port = mask_witness | (N_RX'(1) << port_witness);
        wire wide_count_t old_protection = wide_count_t'(dut.header[port_witness].deficit);
        wire wide_count_t previous_demand = wide_count_t'(dut.used_on_queue[port_witness][mask_witness]);
        wire wide_count_t combined_demand = wide_count_t'(dut.used_on_queue[port_witness][with_port]);
        wire wide_count_t new_demand = wide_count_t'(dut.header[port_witness].cells);
        wire wide_count_t previously_protected = previous_demand < old_protection ?
            previous_demand : old_protection;
        wire wide_count_t remaining_protection = old_protection - previously_protected;
        wire wide_count_t new_protected = new_demand < remaining_protection ? new_demand : remaining_protection;
        wire wide_count_t combined_protected = combined_demand < old_protection ?
            combined_demand : old_protection;

        always_comb if (!mask_witness[port_witness] &&
                (CHECK_GROUP == 156 || (history && rst_n && active))) begin
            // Group 146 proves the exact same-queue sum for both masks.
            // Inserting this port adds its request only to its own queue.
            assume (combined_demand == previous_demand + new_demand);
            a_one_queue_protected_spend_composes: assert (
                previously_protected + new_protected == combined_protected &&
                new_protected <= new_demand && combined_protected <= old_protection);
            if (new_demand != 0)
                a_new_demand_exempts_exactly_the_fully_protected_request: assert (
                    no_new_shared[port_witness][mask_witness] == (new_protected == new_demand));
        end
        if (CHECK_GROUP inside {161, 162}) begin : g_protected_witness
            localparam cell_count_t MINIMUM = CHECK_GROUP == 161 ? cell_count_t'(1) : cell_count_t'(2);
            always @(posedge clk) begin
                assume (dynamic_policy && port_witness == 0 && mask_witness == 0 &&
                    free_desc == desc_count_t'(1) && unreserved == cell_count_t'(N_CELL));
                if (CHECK_GROUP == 162 && history && rst_n && active)
                    c_neighbor_protected_request_commits: cover (reserve_commit[0] &&
                        no_new_shared[0][0] && old_protection == 2 && new_demand == 1);
            end
            for (genvar p = 0; p < N_RX; p++) begin : g_source
                always @(posedge clk)
                    assume (candidate[p] == (p == 0 ? header_candidate_t'{eligible: 1, stage_room: 1,
                        metadata: '{length: 16'd64, default: '0}, default: '0} : '0));
            end
            for (genvar q = 0; q < N_Q; q++) begin : g_policy
                always @(posedge clk)
                    assume (held[q] == 0 && policy[q] == admission_policy_t'{
                        minimum: q == 0 ? MINIMUM : '0, limit: cell_count_t'(N_CELL), default: '0});
            end
        end
    end

    if (CHECK_EMPTY_FLOOR) begin : g_empty_floor_projection
        localparam int SUM_W = CELL_COUNT_W + 1;
        localparam int PRODUCT_W = SUM_W + 13;
        typedef logic [SUM_W-1:0] wide_count_t;
        typedef logic [PRODUCT_W-1:0] wide_product_t;
        wire wide_count_t minimum = wide_count_t'(dut.header[port_witness].minimum);
        wire wide_count_t request = wide_count_t'(dut.header[port_witness].cells);
        wire wide_count_t shared_before = wide_count_t'(dut.empty_shared_q);
        wire wide_count_t excess = request > minimum ? request - minimum : '0;
        wire wide_count_t shared_after = shared_before >= excess ? shared_before - excess : '0;
        wire wide_product_t product = wide_product_t'(dut.header[port_witness].alpha) * wide_product_t'(shared_after);
        wire accepts = excess == 0 || (excess <= shared_before && wide_product_t'(excess) <= (product >> 8));
        always_comb if (dynamic_policy && dut.header[port_witness].route_valid &&
                dut.header[port_witness].length_valid && (CHECK_GROUP == 164 || (history && rst_n && active)))
            a_empty_dynamic_limit_uses_integer_floor: assert (dut.header[port_witness].permanent_limit == !accepts);
        if (CHECK_GROUP inside {167, 168}) begin : g_boundary
            localparam int EMPTY_SHARED = CHECK_GROUP == 167 ? 2 : 3;
            for (genvar p = 0; p < N_RX; p++) begin : g_port
                always @(posedge clk)
                    assume (candidate[p] == (p == 0 ? header_candidate_t'{eligible: 1, stage_room: 1,
                        metadata: '{length: 16'd64, default: '0}, default: '0} : '0));
            end
            for (genvar q = 0; q < N_Q; q++) begin : g_policy
                always @(posedge clk) assume (held[q] == 0 &&
                    policy[q] == admission_policy_t'{limit: cell_count_t'(N_CELL), alpha: 13'd256,
                        minimum: q == N_Q-1 ? cell_count_t'(N_CELL-EMPTY_SHARED) : '0, default: '0});
            end
            always @(posedge clk) begin
                assume (dynamic_policy && port_witness == 0 && free_desc == desc_count_t'(1) &&
                    unreserved == cell_count_t'(N_CELL));
                if (CHECK_GROUP == 168 && history && rst_n && active)
                    c_neighbor_above_empty_floor_grants: cover (
                        shared_before == EMPTY_SHARED && excess == 1 && reserve_commit[0]);
            end
        end
    end
    if (CHECK_GROUP == 175) begin : g_live_floor_equivalence
        localparam int PRODUCT_W = CELL_COUNT_W + 14;
        localparam int MAX_BATCH_CELLS = N_RX * ((MAX_FRAME_BYTES + 63) / 64);
        localparam int MAX_ALPHA = 4096;
        typedef logic [PRODUCT_W:0] cost_t;
        wire cost_t available = cost_t'(allowance_witness);
        wire cost_t debit = cost_t'(debit_witness);
        wire cost_t excess = cost_t'(excess_witness);
        wire cost_t cost = (excess << ALPHA_FRACTION_BITS) + debit;
        wire cost_t remaining = debit <= available ? available - debit : '0;
        wire cost_t floor_cells = remaining >> ALPHA_FRACTION_BITS;

        // Unsigned and widened before either the debit addition or shift.
        // The debit guard is needed even when excess is zero.
        always_comb begin
            a_scaled_comparison_is_the_integer_floor: assert (
                (cost <= available) == (debit <= available && excess <= floor_cells));
            if (available <= cost_t'(MAX_ALPHA * N_CELL) &&
                    debit <= cost_t'(MAX_ALPHA * MAX_BATCH_CELLS) &&
                    excess <= cost_t'(N_CELL + MAX_BATCH_CELLS))
                a_legal_live_comparison_has_room_for_the_carry: assert (!cost[PRODUCT_W]);
        end
    end

    if (CHECK_GROUP == 176) begin : g_first_queue_contribution
        wire [N_RX-1:0] members, representatives, legal_member;
        localparam int DEMAND_W = $clog2(N_RX * ((MAX_FRAME_BYTES + 63) / 64) + 1);
        typedef logic [DEMAND_W-1:0] demand_t;
        demand_t [N_RX-1:0] cells, spends;
        demand_t member_demand, protected_spend;
        for (genvar p = 0; p < N_RX; p++) begin : g_port
            localparam logic [N_RX-1:0] EARLIER = (N_RX'(1) << p) - 1'b1;
            wire cell_count_t deficit = dut.header[p].deficit;
            wire demand_t demand = dut.used_on_queue[p][mask_witness];
            assign legal_member[p] = !mask_witness[p] ||
                (dut.header[p].route_valid && dut.header[p].length_valid);
            assign members[p] = mask_witness[p] && dut.header[p].qid == queue_witness;
            assign representatives[p] = members[p] && (members & EARLIER) == '0;
            assign cells[p] = members[p] ? demand_t'(dut.header[p].cells) : '0;
            assign spends[p] = representatives[p] ?
                (deficit >= cell_count_t'(demand) ? demand : demand_t'(deficit)) : '0;
        end
        always_comb begin
            member_demand = '0;
            protected_spend = '0;
            for (int p = 0; p < N_RX; p++) begin
                member_demand += cells[p];
                protected_spend += spends[p];
            end
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_selected
            always_comb if ((&legal_member) && members[p]) begin
                // Group 146 independently checks the exact target-queue
                // reduction for this mask, and all valid headers of one
                // queue see the same prepared minimum and held deficit.
                a_mask_represents_each_contributing_queue_once: assert ($onehot(representatives));
                a_representative_spends_only_its_queue_protection: assert (
                    protected_spend == (dut.header[p].deficit >= cell_count_t'(member_demand) ?
                        member_demand : demand_t'(dut.header[p].deficit)));
            end
        end
        always_comb if (members == '0)
            a_absent_queue_has_no_protected_spend: assert (protected_spend == 0);
    end
    if (CHECK_GROUP == 180) begin : g_masked_queue_sum
        localparam int DEMAND_W = $clog2(N_RX * ((MAX_FRAME_BYTES + 63) / 64) + 1);
        typedef logic [DEMAND_W-1:0] demand_t;
        for (genvar mask = 0; mask < (1 << N_RX); mask++) begin : g_mask
            demand_t [N_RX-1:0] terms;
            demand_t protected_spend;
            for (genvar p = 0; p < N_RX; p++) begin : g_lane
                wire demand_t demand = dut.used_on_queue[p][mask];
                wire cell_count_t deficit = dut.header[p].deficit;
                logic has_predecessor;
                always_comb begin
                    has_predecessor = 0;
                    for (int earlier = 0; earlier < p; earlier++)
                        if ((mask & (1 << earlier)) != 0)
                            has_predecessor |= dut.header[earlier].qid == dut.header[p].qid;
                end
                assign terms[p] = (mask & (1 << p)) == 0 || has_predecessor ? '0 :
                    (deficit >= cell_count_t'(demand) ? demand : demand_t'(deficit));
            end
            always_comb begin
                protected_spend = '0;
                for (int p = 0; p < N_RX; p++)
                    protected_spend += terms[p];
                // Group 176 selects exactly one term for a legal queue,
                // and group 146 supplies the exact total and queue demand.
                a_masked_shared_uses_the_first_queue_terms: assert (
                    dut.used_shared[mask] == dut.used_cells[mask] - protected_spend);
            end
        end
    end

    if (CHECK_GROUP == 181) begin : g_live_floor_wiring
        localparam int PRODUCT_W = CELL_COUNT_W + 14;
        typedef logic [PRODUCT_W:0] cost_t;
        for (genvar p = 0; p < N_RX; p++) begin : g_port
            for (genvar mask = 0; mask < (1 << N_RX); mask++) begin : g_mask
                if ((mask & (1 << p)) == 0) begin : g_prefix
                    localparam int JOINED = mask | (1 << p);
                    `define TM20_FLOOR_SCENARIO dut.g_classify[p].g_earlier[mask].g_possible
                    wire cost_t excess = cost_t'(`TM20_FLOOR_SCENARIO.excess);
                    wire cost_t allowance = cost_t'(dut.g_classify[p].allowance);
                    wire cost_t debit = cost_t'(`TM20_FLOOR_SCENARIO.used_alpha);
                    wire cost_t widened = (excess << ALPHA_FRACTION_BITS) + debit;
                    wire cost_t held_after = cost_t'(dut.header[p].old_held) +
                        cost_t'(dut.used_on_queue[p][JOINED]);
                    wire cost_t minimum = cost_t'(dut.header[p].minimum);
                    wire cost_t new_excess = held_after > minimum ? held_after - minimum : '0;
                    wire cost_t alpha = cost_t'(dut.header[p].alpha);
                    wire cost_t old_shared = cost_t'(dut.shared);
                    wire cost_t requested_shared = cost_t'(dut.used_shared[JOINED]);
                    disposition_code_t expected_reason;
                    wire too_much_shared = cell_count_t'(dut.used_shared[JOINED]) > dut.shared;
                    always_comb begin
                        // Bind the arithmetic cut to the production terms.
                        // The protected exemption and shared-capacity
                        // predicate precede the live integer comparison.
                        a_live_queue_charge_uses_the_widened_operands: assert (
                            cost_t'(`TM20_FLOOR_SCENARIO.after_reserve) == held_after && excess == new_excess);
                        a_actual_live_products_use_the_shared_operands: assert (
                            allowance == alpha * old_shared && debit == alpha * requested_shared);
                        a_actual_live_threshold_has_no_truncation: assert (
                            cost_t'(`TM20_FLOOR_SCENARIO.threshold_cost) == widened);
                        a_actual_live_classifier_uses_scaled_comparison: assert (
                            `TM20_FLOOR_SCENARIO.dynamic_limit == (!`TM20_FLOOR_SCENARIO.x_zero &&
                                (too_much_shared || widened > allowance)));

                        expected_reason = COMMITTED;
                        if (!dut.header[p].route_valid) expected_reason = BAD_ROUTE;
                        else if (!dut.header[p].length_valid) expected_reason = BAD_LENGTH;
                        else if (dut.header[p].permanent_limit) expected_reason = QUEUE_LIMIT;
                        else if (int'(free_desc) <= $countones(mask)) expected_reason = NO_DESCRIPTOR;
                        else if (unreserved < cell_count_t'(dut.used_cells[JOINED])) expected_reason = NO_CELLS;
                        else if (!`TM20_FLOOR_SCENARIO.x_zero &&
                                (too_much_shared || widened > allowance)) expected_reason = QUEUE_LIMIT;
                        if (dynamic_policy)
                            a_dynamic_case_preserves_rejection_precedence: assert (
                                dut.scenario_reason[p][mask] == expected_reason);
                    end
                    `undef TM20_FLOOR_SCENARIO
                end
            end
        end
    end
endmodule
