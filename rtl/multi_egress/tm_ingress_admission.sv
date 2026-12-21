// Evaluate a complete rotating DROP prefix from old pool state.
module tm_ingress_admission #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`undef TM_MULTI_ANSI_TYPES
`include "tm_ingress_types.svh"
) (
    input logic clk, rst_n, active, dynamic_policy,
    input cell_count_t unreserved,
    input desc_count_t free_desc,
    input cell_count_t [N_Q-1:0] held,
    input admission_policy_t [N_Q-1:0] policy,
    input header_candidate_t [N_RX-1:0] candidate,
    output admission_decision_t [N_RX-1:0] decision,
    output logic [N_RX-1:0] reserve_commit,
    output cell_count_t [N_RX-1:0] reserve_cells,
    output qid_t [N_RX-1:0] reserve_qid
);
`include "tm_multi_validate.svh"
    import tm_multi_fixed::*;

    localparam int SUM_W = CELL_COUNT_W + 1;
    localparam int PROTECTED_W = CELL_COUNT_W + $clog2(N_Q);
    localparam int PRODUCT_W = SUM_W + 13;
    localparam int MASK_COUNT = 1 << N_RX;
    localparam int BATCH_CELL_W = $clog2(N_RX * ((MAX_FRAME_BYTES+63)/64) + 1);
    localparam type sum_t = logic [SUM_W-1:0];
    localparam type protected_t = logic [PROTECTED_W-1:0];
    localparam type product_t = logic [PRODUCT_W-1:0];
    localparam type request_mask_t = logic [N_RX-1:0];
    localparam type batch_cell_t = logic [BATCH_CELL_W-1:0];
    localparam type batch_count_t = logic [$clog2(N_RX+1)-1:0];

    typedef struct packed {
        logic route_valid;
        logic length_valid;
        qid_t qid;
        cell_count_t cells;
        cell_count_t old_held;
        cell_count_t deficit;
        cell_count_t limit;
        cell_count_t minimum;
        logic [12:0] alpha;
        logic permanent_limit;
    } header_t;

    rx_id_t cursor_q;
    header_t [N_RX-1:0] header;
    protected_t [N_Q-1:1] minimum_tree, deficit_tree;
    cell_count_t shared, empty_shared_q;
    cell_count_t [N_Q-1:0] protected_minimum_q;
    batch_cell_t [MASK_COUNT-1:0] used_cells, used_shared;
    batch_cell_t [N_RX-1:0][MASK_COUNT-1:0] used_on_queue;
    logic [N_RX-1:0][MASK_COUNT-1:0] scenario_grant;
    disposition_code_t [N_RX-1:0][MASK_COUNT-1:0] scenario_reason;
    logic [N_RX-1:0][MASK_COUNT-1:0] resolved;
    logic [N_RX-1:0] service, grant;
    disposition_code_t [N_RX-1:0] reason;

    // From the leaves up, a balanced tree reduces the old protected minima.
    // Each bottom node adds two queues, and node zero is unused.
    for (genvar node = 1; node < N_Q; node++) begin : g_reduction
        if (node >= N_Q/2) begin : g_leaf
            localparam int LEFT = 2*node - N_Q;
            localparam int RIGHT = LEFT + 1;
            wire cell_count_t left_deficit = protected_minimum_q[LEFT] > held[LEFT] ?
                protected_minimum_q[LEFT] - held[LEFT] : '0;
            wire cell_count_t right_deficit = protected_minimum_q[RIGHT] > held[RIGHT] ?
                protected_minimum_q[RIGHT] - held[RIGHT] : '0;
            assign deficit_tree[node] = protected_t'(left_deficit) + protected_t'(right_deficit);
            assign minimum_tree[node] = protected_t'(policy[LEFT].minimum) +
                protected_t'(policy[RIGHT].minimum);
        end else begin : g_sum
            assign deficit_tree[node] = deficit_tree[2*node] + deficit_tree[2*node+1];
            assign minimum_tree[node] = minimum_tree[2*node] + minimum_tree[2*node+1];
        end
    end
    assign shared = deficit_tree[1] <= protected_t'(unreserved) ?
        unreserved - cell_count_t'(deficit_tree[1]) : '0;
    // The caller commits policy only stopped and idle. Prepare the dynamic
    // terms on every stopped edge, including the edge that commits RUN.
    // These terms are ready for the first active edge of each RUN period.
    always_ff @(posedge clk) begin
        if (!active) begin
            for (int queue_index = 0; queue_index < N_Q; queue_index++)
                protected_minimum_q[queue_index] <= dynamic_policy ? policy[queue_index].minimum : '0;
            empty_shared_q <= minimum_tree[1] <= protected_t'(N_CELL) ?
                cell_count_t'(N_CELL) - cell_count_t'(minimum_tree[1]) : '0;
        end
    end

    function automatic logic fits_dynamic(
        input sum_t excess, new_shared_use, available,
        input logic [12:0] alpha
    );
        product_t product;
        sum_t remainder;
        remainder = available >= new_shared_use ? available - new_shared_use : '0;
        product = product_t'(alpha) * product_t'(remainder);
        // Integer e <= floor(p/256) is equivalent to 256*e <= p.
        return new_shared_use == '0 ||
            (new_shared_use <= available && (product_t'(excess) << ALPHA_FRACTION_BITS) <= product);
    endfunction

    for (genvar port = 0; port < N_RX; port++) begin : g_header
        always_comb begin
            logic [15:0] length;
            sum_t empty_excess;

            length = candidate[port].metadata.length;
            header[port] = '0;
            header[port].route_valid = candidate[port].metadata.destination < 8'(N_TX) &&
                candidate[port].metadata.traffic_class < 8'(N_CLASS);
            header[port].length_valid =
                length >= 16'(MIN_FRAME_BYTES) && length <= 16'(MAX_FRAME_BYTES);
            empty_excess = '0;
            if (header[port].route_valid) begin
                header[port].qid = {tx_id_t'(candidate[port].metadata.destination),
                    class_id_t'(candidate[port].metadata.traffic_class)};
                header[port].old_held = held[header[port].qid];
                header[port].limit = policy[header[port].qid].limit;
                header[port].minimum = protected_minimum_q[header[port].qid];
                header[port].alpha = policy[header[port].qid].alpha;
                header[port].deficit = header[port].minimum > header[port].old_held ?
                    header[port].minimum - header[port].old_held : '0;
                if (header[port].length_valid) begin
                    header[port].cells = cell_count_t'(length >> 6) +
                        cell_count_t'(length[5:0] != '0);
                    empty_excess = header[port].cells > header[port].minimum ?
                        sum_t'(header[port].cells) - sum_t'(header[port].minimum) : '0;
                    header[port].permanent_limit = dynamic_policy ?
                        !fits_dynamic(empty_excess, empty_excess, sum_t'(empty_shared_q),
                                      header[port].alpha) :
                        header[port].cells > header[port].limit;
                end
            end
        end
    end

    // A mask denotes a hypothetical set of actual earlier grants. No term
    // uses a return from this edge. Each queue contributes its protected credit
    // once, even if multiple masked ingresses share the queue.
    for (genvar mask = 0; mask < MASK_COUNT; mask++) begin : g_mask
        for (genvar port = 0; port < N_RX; port++) begin : g_queue
            always_comb begin
                used_on_queue[port][mask] = '0;
                for (int peer = 0; peer < N_RX; peer++) begin
                    if ((mask & (1 << peer)) != 0 && header[peer].qid == header[port].qid)
                        used_on_queue[port][mask] += batch_cell_t'(header[peer].cells);
                end
            end
        end
        always_comb begin
            logic first_on_queue;
            batch_cell_t protected_cells;
            used_cells[mask] = '0;
            protected_cells = '0;
            first_on_queue = 1'b0;
            for (int port = 0; port < N_RX; port++) begin
                if ((mask & (1 << port)) != 0) begin
                    used_cells[mask] += batch_cell_t'(header[port].cells);
                    first_on_queue = 1'b1;
                    for (int peer = 0; peer < port; peer++) begin
                        if ((mask & (1 << peer)) != 0 && header[peer].qid == header[port].qid)
                            first_on_queue = 1'b0;
                    end
                    if (first_on_queue)
                        protected_cells += header[port].deficit >=
                            cell_count_t'(used_on_queue[port][mask]) ?
                            used_on_queue[port][mask] : batch_cell_t'(header[port].deficit);
                end
            end
            used_shared[mask] = used_cells[mask] - protected_cells;
        end
    end

    for (genvar port = 0; port < N_RX; port++) begin : g_classify
        product_t allowance;
        assign allowance = product_t'(header[port].alpha) * product_t'(shared);

        for (genvar earlier = 0; earlier < MASK_COUNT; earlier++) begin : g_earlier
            if ((earlier & (1 << port)) == 0) begin : g_possible
                localparam int WITH_CURRENT = earlier | (1 << port);
                localparam int EARLIER_DESCRIPTORS = $countones(earlier);
                sum_t after_reserve, excess;
                product_t used_alpha, threshold_cost;
                logic x_zero, dynamic_limit;
                assign after_reserve = sum_t'(header[port].old_held) +
                    sum_t'(used_on_queue[port][WITH_CURRENT]);
                assign excess = after_reserve > sum_t'(header[port].minimum) ?
                    after_reserve - sum_t'(header[port].minimum) : '0;
                assign x_zero = header[port].deficit >= cell_count_t'(used_on_queue[port][WITH_CURRENT]);
                // For x > 0, compare 256*E_next + alpha*X to alpha*S_old.
                // X is all shared credit used by this mask, including this request.
                assign used_alpha = product_t'(header[port].alpha) *
                    product_t'(used_shared[WITH_CURRENT]);
                assign threshold_cost = (product_t'(excess) << ALPHA_FRACTION_BITS) + used_alpha;
                assign dynamic_limit = !x_zero &&
                    (cell_count_t'(used_shared[WITH_CURRENT]) > shared || threshold_cost > allowance);

                always_comb begin
                    scenario_reason[port][earlier] = COMMITTED;
                    if (!header[port].route_valid) scenario_reason[port][earlier] = BAD_ROUTE;
                    else if (!header[port].length_valid) scenario_reason[port][earlier] = BAD_LENGTH;
                    else if (header[port].permanent_limit) scenario_reason[port][earlier] = QUEUE_LIMIT;
                    else if (free_desc <= desc_count_t'(EARLIER_DESCRIPTORS))
                        scenario_reason[port][earlier] = NO_DESCRIPTOR;
                    else if (unreserved < cell_count_t'(used_cells[WITH_CURRENT]))
                        scenario_reason[port][earlier] = NO_CELLS;
                    else if (dynamic_policy ? dynamic_limit :
                             after_reserve > sum_t'(header[port].limit))
                        scenario_reason[port][earlier] = QUEUE_LIMIT;
                end

                assign scenario_grant[port][earlier] =
                    candidate[port].eligible && (candidate[port].stage_room || candidate[port].malformed)
                    && scenario_reason[port][earlier] == COMMITTED;
            end else begin : g_unused
                assign scenario_grant[port][earlier] = 1'b0;
                assign scenario_reason[port][earlier] = COMMITTED;
            end
        end
    end

    function automatic request_mask_t prefix_mask(input int start, offset);
        request_mask_t mask;
        mask = '0;
        for (int prior = 0; prior < offset; prior++)
            mask[(start+prior) % N_RX] = 1'b1;
        return mask;
    endfunction

    // Check each possible set in parallel for consistency with the rotating
    // prefix. For each starting port exactly one set satisfies every lane.
    for (genvar start = 0; start < N_RX; start++) begin : g_order
        for (genvar mask = 0; mask < MASK_COUNT; mask++) begin : g_result
            logic [N_RX-1:0] match_bits;
            for (genvar offset = 0; offset < N_RX; offset++) begin : g_match
                localparam int PORT = (start+offset) % N_RX;
                localparam request_mask_t EARLIER = request_mask_t'(mask) & prefix_mask(start, offset);
                assign match_bits[offset] = scenario_grant[PORT][EARLIER] == 1'((mask >> PORT) & 1);
            end
            assign resolved[start][mask] = (cursor_q == rx_id_t'(start)) && (&match_bits);
        end
    end

    for (genvar port = 0; port < N_RX; port++) begin : g_service
        always_comb begin
            logic [2:0] code;
            code = '0;
            grant[port] = 1'b0;
            for (int start = 0; start < N_RX; start++) begin
                for (int mask = 0; mask < MASK_COUNT; mask++) begin
                    if (resolved[start][mask]) begin
                        code |= 3'(scenario_reason[port]
                            [request_mask_t'(mask) & prefix_mask(start, (port+N_RX-start)%N_RX)]);
                        grant[port] |= 1'((mask >> port) & 1);
                    end
                end
            end
            reason[port] = disposition_code_t'(code);
        end
        assign service[port] = active && candidate[port].eligible &&
            (grant[port] || reason[port] != COMMITTED);
    end

    admission_decision_t [N_RX-1:0] physical_decision;
    for (genvar port = 0; port < N_RX; port++) begin : g_decision
        assign physical_decision[port] = '{
            present: service[port], ingress: rx_id_t'(port), metadata: candidate[port].metadata,
            result: grant[port] ? RX_GRANT : RX_REJECT, reason: reason[port],
            route_valid: header[port].route_valid, qid: header[port].qid,
            requested: header[port].cells
        };
    end

    for (genvar lane = 0; lane < N_RX; lane++) begin : g_dense_lane
        always_comb begin
            request_mask_t precedes;
            batch_count_t preceding_count;
            decision[lane] = '0;
            reserve_commit[lane] = 1'b0;
            reserve_cells[lane] = '0;
            reserve_qid[lane] = '0;
            for (int port = 0; port < N_RX; port++) begin
                precedes = '0;
                for (int start = 0; start < N_RX; start++) begin
                    if (cursor_q == rx_id_t'(start))
                        precedes |= prefix_mask(start, (port+N_RX-start)%N_RX);
                end
                preceding_count = batch_count_t'($countones(service & precedes));
                if (service[port] && preceding_count == batch_count_t'(lane)) begin
                    decision[lane] |= physical_decision[port];
                    reserve_commit[lane] |= grant[port];
                    if (grant[port]) begin
                        reserve_cells[lane] |= header[port].cells;
                        reserve_qid[lane] |= header[port].qid;
                    end
                end
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) cursor_q <= '0;
        else if (decision[0].present) cursor_q <= decision[0].ingress + rx_id_t'(1);
    end
endmodule
