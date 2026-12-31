module ingress_queue_order_formal #(
    parameter int CHECK_GROUP = 182,
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n,
    input queue_publication_t publication,
    input tm_queue_pkg::selection_t [N_TX-1:0] select_head,
    input qid_t watched_queue,
    input desc_id_t watched_descriptor, watched_position,
    input logic [$clog2($bits(queue_metadata_t))-1:0] metadata_bit
);
    queue_publication_t published;
    queue_dispatch_t [N_TX-1:0] dispatched;
    queue_binding_t [N_TX-1:0] binding;
    queue_head_t [N_Q-1:0] head;
    logic [N_Q-1:0] active;
    desc_count_t [N_Q-1:0] depth;
    tm_queues #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .publication, .select_head,
        .published, .dispatched, .binding, .head, .active, .depth
    );

    wire tx_id_t lane = tx_id_t'(int'(watched_queue) / N_CLASS);
    wire class_id_t traffic_class = class_id_t'(int'(watched_queue) % N_CLASS);
    desc_id_t [N_DESC-1:0] order, position;
    logic [N_DESC-1:0] member, queue_live, popped;
    qid_t [N_DESC-1:0] resident_queue;
    always_comb begin
        popped = '0;
        for (int p = 0; p < N_TX; p++)
            if (dispatched[p].present)
                popped[dispatched[p].desc] = 1;
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            queue_live <= '0;
        else
            queue_live <= (queue_live & ~popped) |
                (publication.present ? (N_DESC'(1) << publication.desc) : '0);
    end
    always @(posedge clk) if (publication.present)
        resident_queue[publication.desc] <= publication.qid;
    desc_id_t first, insertion;
    desc_count_t count;
    wire desc_id_t last = insertion - desc_id_t'(1);
    wire append = rst_n && publication.present && publication.qid == watched_queue;
    wire remove = rst_n && count != 0 && select_head[lane].present &&
        select_head[lane].traffic_class == traffic_class;
    wire desc_id_t expected_head = order[first];
    wire foreign_link_write = rst_n && publication.present && publication.qid != watched_queue &&
        int'(publication.qid) / N_CLASS == int'(lane) && dut.append_link[publication.qid];
    localparam int META_BITS = $bits(queue_metadata_t);
    wire [META_BITS-1:0] published_fields = publication.metadata;
    wire [META_BITS-1:0] stored_fields = dut.head_cache.metadata[watched_descriptor];
    wire [META_BITS-1:0] head_fields = head[watched_queue].metadata;
    logic last_published_bit;
    always @(posedge clk) if (publication.present && publication.desc == watched_descriptor)
        last_published_bit <= published_fields[metadata_bit];

    wire stored_metadata_matches = !queue_live[watched_descriptor] ||
        stored_fields[metadata_bit] == last_published_bit;
    wire head_metadata_matches = !member[watched_descriptor] || position[watched_descriptor] != first ||
        head_fields[metadata_bit] == last_published_bit;
    logic history = 0;
    always @(posedge clk) begin
        history <= 1;
        assume (int'(metadata_bit) < META_BITS);
        if (CHECK_GROUP == 182)
            assume (rst_n);
        else if (CHECK_GROUP == 183 && !history)
            assume (!rst_n);
        if (history)
            assume ($stable({watched_queue, watched_descriptor, watched_position, metadata_bit}));
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            first <= 0;
            insertion <= 0;
            count <= 0;
            member <= '0;
        end else begin
            if (remove) begin
                first <= first + 1'b1;
                member[expected_head] <= 0;
            end
            if (append) begin
                insertion <= insertion + 1'b1;
                member[publication.desc] <= 1;
            end
            count <= count + desc_count_t'(append) - desc_count_t'(remove);
        end
    end
    always @(posedge clk) if (append) begin
        order[insertion] <= publication.desc;
        position[publication.desc] <= insertion;
    end

    wire desc_id_t rank = position[watched_descriptor] - first;
    wire desc_id_t rank_successor = order[position[watched_descriptor] + 1'b1];
    wire desc_id_t head_successor = order[first + 1'b1];

    // A two-state preservation check. Instantiate the universally quantified
    // inverse and adjacency hypotheses only at old slots used by this edge.
    function automatic bit inverse_at(input desc_id_t slot);
        return int'(desc_id_t'(slot - first)) >= int'(count) ||
            (member[order[slot]] && position[order[slot]] == slot);
    endfunction
    wire inverse_member = !member[watched_descriptor] ||
        (int'(rank) < int'(count) && order[position[watched_descriptor]] == watched_descriptor);
    function automatic bit member_agrees_with_route(input desc_id_t id);
        return member[id] == (queue_live[id] && resident_queue[id] == watched_queue);
    endfunction
    wire endpoints = depth[watched_queue] == count && head[watched_queue].present == (count != 0) &&
        (count == 0 || (head[watched_queue].desc == expected_head &&
                       dut.queue_state[watched_queue].tail == order[last]));
    wire old_pop_matches = (dispatched[lane].present && dispatched[lane].qid == watched_queue) == remove &&
        (!remove || (dispatched[lane].desc == expected_head && member[expected_head] &&
            binding[lane].desc == expected_head && binding[lane].qid == watched_queue));

    for (genvar p = 0; p < N_TX; p++) begin : g_bank
        wire watched_link = !member[watched_descriptor] || int'(rank) + 1 >= int'(count) ||
            dut.links.g_bank[p].next_link[watched_descriptor] == rank_successor;
        always @(posedge clk) if (lane == tx_id_t'(p)) begin
            if (CHECK_GROUP == 182 && !history) begin
                assume (watched_link);
                assume (int'(count) < 2 || dut.links.g_bank[p].next_link[expected_head] == head_successor);
            end else if (history && rst_n && CHECK_GROUP inside {182, 183})
                a_link_step_keeps_independent_next_fifo_member: assert (watched_link);
        end
    end

    always @(posedge clk) begin
        // Caller must prove that a fresh RX publication was not already
        // queued. All other premises below are instances of the old
        // queue, route and ring invariants, not caller restrictions.
        if (CHECK_GROUP inside {182, 183})
            assume (!publication.present || !queue_live[publication.desc]);
        if (CHECK_GROUP == 182 && !history) begin
            assume (member_agrees_with_route(watched_descriptor));
            assume (member_agrees_with_route(publication.desc));
            if (foreign_link_write) begin
                automatic desc_id_t foreign_tail = dut.queue_state[publication.qid].tail;
                assume (queue_live[foreign_tail] && resident_queue[foreign_tail] == publication.qid);
                assume (member_agrees_with_route(foreign_tail));
            end
            for (int p = 0; p < N_TX; p++)
                if (dispatched[p].present) begin
                    assume (queue_live[dispatched[p].desc] &&
                        resident_queue[dispatched[p].desc] == dispatched[p].qid &&
                        int'(dispatched[p].qid) / N_CLASS == p);
                    assume (member_agrees_with_route(dispatched[p].desc));
                end
            assume (int'(count) <= N_DESC);
            // At full capacity the inverse positional relation is an
            // injection of N_DESC positions into all N_DESC descriptor
            // values, so every descriptor is a member.
            if (int'(count) == N_DESC)
                assume (&member);
            assume (insertion == first + desc_id_t'(count));
            assume (inverse_member && inverse_at(watched_position) && inverse_at(first) && inverse_at(last));
            assume (inverse_at(first + 1'b1));
            assume (member_agrees_with_route(expected_head) && member_agrees_with_route(order[last]) &&
                member_agrees_with_route(head_successor));
            if (member[watched_descriptor])
                assume (inverse_at(position[watched_descriptor] + 1'b1));
            assume (endpoints && stored_metadata_matches && head_metadata_matches);
        end
        if (rst_n && CHECK_GROUP inside {182, 183} && (history || CHECK_GROUP == 182))
            a_pop_uses_independent_fifo_head: assert (old_pop_matches);
        if (rst_n && CHECK_GROUP inside {182, 183} && (history || CHECK_GROUP == 182))
            a_binding_keeps_the_fifo_head_metadata: assert (!remove ||
                binding[lane].metadata == head[watched_queue].metadata);
        if (history && rst_n && CHECK_GROUP inside {182, 183}) begin
            a_live_metadata_belongs_to_its_latest_publication: assert (stored_metadata_matches);
            a_head_metadata_belongs_to_the_live_member: assert (head_metadata_matches);
            a_indexed_queue_matches_global_route_membership: assert (member_agrees_with_route(watched_descriptor));
            a_live_queue_tail_names_its_routed_member: assert (count == 0 ||
                (queue_live[order[last]] && resident_queue[order[last]] == watched_queue));
            a_live_queue_head_names_its_routed_member: assert (count == 0 ||
                (queue_live[expected_head] && resident_queue[expected_head] == watched_queue));
            a_fifo_member_preserves_its_inverse_position: assert (inverse_member);
            a_fifo_position_preserves_its_live_member: assert (inverse_at(watched_position));
            a_production_endpoint_step_preserves_shadow_order: assert (endpoints);
            a_queue_count_stays_legal: assert (int'(count) <= N_DESC);
            a_queue_endpoints_preserve_count: assert (insertion == first + desc_id_t'(count));
        end
    end
    if (CHECK_GROUP inside {184, 185}) begin : g_refill_witness
        localparam int PUBLICATIONS = CHECK_GROUP == 184 ? 2 : 3;
        logic [3:0] cycle = 0;
        always @(posedge clk) begin
            if (cycle != 15)
                cycle <= cycle + 1'b1;
            assume (rst_n == (cycle >= 2));
            assume (watched_queue == 0 && watched_descriptor == 1 && watched_position == 1);
            assume (publication == queue_publication_t'{
                present: cycle >= 2 && cycle < 2 + PUBLICATIONS,
                qid: '0, desc: desc_id_t'(cycle - 2),
                metadata: '{length: 16'd64, cells: cell_count_t'(1), default: '0}});
            if (history && rst_n && $past(remove && count > 1)) begin
                a_refill_uses_independent_next_fifo_member: assert (
                    head[watched_queue].present && head[watched_queue].desc == expected_head);
                if (CHECK_GROUP == 185)
                    c_neighbor_refills_the_old_nonterminal_queue: cover (
                        count == 2 && expected_head == desc_id_t'(1) && head[watched_queue].desc == expected_head);
            end
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            always @(posedge clk) assume (select_head[p].present == (p == 0 && cycle == 2 + PUBLICATIONS) &&
                select_head[p].traffic_class == 0);
        end
    end
    if (CHECK_GROUP == 186) begin : g_queue_turnover
        logic [3:0] cycle = 0;
        logic published_zero_before, popped_zero_before;
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                published_zero_before <= 0;
                popped_zero_before <= 0;
            end else begin
                if (append && publication.desc == 0)
                    published_zero_before <= 1;
                if (remove && expected_head == 0)
                    popped_zero_before <= 1;
            end
        end
        always @(posedge clk) begin
            if (cycle != 15)
                cycle <= cycle + 1'b1;
            assume (rst_n == (cycle >= 2) && watched_queue == 0);
            assume (publication == queue_publication_t'{
                present: cycle inside {2, 3, 4, 6}, qid: '0,
                desc: cycle == 6 ? '0 : desc_id_t'(cycle - 2),
                metadata: '{length: 16'd64, cells: cell_count_t'(1), tag_value: 16'(cycle), default: '0}});
            if (history && rst_n) begin
                c_queue_accepts_empty_publication: cover ($past(rst_n && count == 0 && append) &&
                    head[watched_queue].present && head[watched_queue].desc == 0);
                c_queue_exchanges_an_old_singleton: cover (count == 1 && remove && append &&
                    dispatched[lane].present && dispatched[lane].desc == 0 && publication.desc == 1);
                c_live_queue_refills_from_the_old_second_member: cover ($past(rst_n && remove && count == 2) &&
                    head[watched_queue].present && head[watched_queue].desc == 2);
                c_queue_reuses_an_old_descriptor_with_new_metadata: cover (published_zero_before &&
                    popped_zero_before && remove && head[watched_queue].desc == 0 && head[watched_queue].metadata.tag_value == 6);
                c_youngest_frame_drains_to_empty: cover (cycle == 8 && count == 0 && !head[watched_queue].present);
            end
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            always @(posedge clk) assume (select_head[p].present == (p == 0 && cycle inside {3, 5, 6, 7}) &&
                select_head[p].traffic_class == 0);
        end
    end
endmodule
