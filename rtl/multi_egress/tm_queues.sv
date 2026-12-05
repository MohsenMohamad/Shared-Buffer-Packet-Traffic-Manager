// Queue publication and binding use the same sampled edge as their events.
module tm_queues #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`include "tm_multi_types.svh"
`undef TM_MULTI_ANSI_TYPES
) (
    input  logic clk, rst_n,
    input  publication_t publication,
    input  tm_queue_pkg::selection_t [N_TX-1:0] select_head,
    output publication_t published,
    output dispatches_t dispatched,
    output publication_t [N_TX-1:0] binding,
    output publication_t [N_Q-1:0] head,
    output logic [N_Q-1:0] active,
    output desc_count_t [N_Q-1:0] depth
);
`include "tm_multi_validate.svh"

    typedef struct packed {
        logic active;
        desc_id_t head;
        desc_id_t tail;
        desc_count_t depth;
    } queue_state_t;

    // The descriptor address and queue coordinate reconstruct the rest of the owner.
    typedef struct packed {
        frame_id_t frame;
        tm_multi_fixed::opaque_tag_t tag_value;
        cell_id_t head;
        cell_count_t cells;
        logic [15:0] length;
        logic [1:0] original_ecn;
        logic mark_request;
    } metadata_t;

    queue_state_t [N_Q-1:0] queue_state, next_state;
    logic [N_Q-1:0] take_publication, follow_successor, append_link;
    metadata_t publication_metadata;
    metadata_t [N_Q-1:0] cached;
    qid_t [N_TX-1:0] selected_qid;
    desc_id_t [N_TX-1:0] selected_head, successor;
    logic [N_TX-1:0] pop;
    logic publish;
    qid_t publication_qid;
    tx_id_t publication_egress;

    assign publish = rst_n && publication.present;
    assign publication_qid = publication.owner.qid;
    assign publication_egress = tx_id_t'(publication_qid >> $bits(class_id_t));
    assign publication_metadata = '{
        frame: publication.owner.frame,
        tag_value: publication.owner.tag_value,
        head: publication.head,
        cells: publication.cells,
        length: publication.length,
        original_ecn: publication.original_ecn,
        mark_request: publication.mark_request
    };
    always_comb begin
        published = publication;
        published.present = publish;
    end

    for (genvar egress = 0; egress < N_TX; egress++) begin : g_dispatch
        assign selected_qid[egress] = {tx_id_t'(egress), select_head[egress].traffic_class};
        assign selected_head[egress] = queue_state[selected_qid[egress]].head;
        assign pop[egress] = select_head[egress].present && head[selected_qid[egress]].present;
        always_comb begin
            binding[egress] = head[selected_qid[egress]];
            binding[egress].present = pop[egress];
            dispatched[egress] = '{
                present: pop[egress],
                owner: binding[egress].owner,
                length: binding[egress].length
            };
        end
    end

    tm_queue_links #(
        .N_TX(N_TX), .N_DESC(N_DESC), .desc_id_t(desc_id_t), .tx_id_t(tx_id_t)
    ) links (
        .clk, .write_link(append_link[publication_qid]),
        .write_egress(publication_egress),
        .write_tail(queue_state[publication_qid].tail),
        .write_successor(publication.owner.desc), .lookup_head(selected_head), .successor
    );

    tm_queue_head_cache #(
        .N_TX(N_TX), .N_CLASS(N_CLASS), .N_DESC(N_DESC),
        .desc_id_t(desc_id_t), .metadata_t(metadata_t)
    ) head_cache (
        .clk, .publish, .publication_desc(publication.owner.desc), .publication_metadata,
        .successor, .take_publication, .follow_successor, .cached
    );

    for (genvar queue_id = 0; queue_id < N_Q; queue_id++) begin : g_queue
        localparam int EGRESS = queue_id / N_CLASS;
        localparam qid_t QID = qid_t'(queue_id);
        logic append, remove;

        assign append = publish && publication_qid == QID;
        assign remove = pop[EGRESS] && selected_qid[EGRESS] == QID;

        tm_queue_merge #(
            .state_t(queue_state_t), .desc_id_t(desc_id_t), .desc_count_t(desc_count_t)
        ) merge (
            .old_state(queue_state[queue_id]), .append, .remove,
            .publication_desc(publication.owner.desc), .successor(successor[EGRESS]),
            .next_state(next_state[queue_id]), .take_publication(take_publication[queue_id]),
            .follow_successor(follow_successor[queue_id]), .append_link(append_link[queue_id])
        );

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                queue_state[queue_id] <= '0;
            else if (append || remove)
                queue_state[queue_id] <= next_state[queue_id];
        end

        assign active[queue_id] = rst_n && queue_state[queue_id].active;
        assign depth[queue_id] = queue_state[queue_id].depth;
        assign head[queue_id] = '{
            present: active[queue_id],
            owner: '{
                frame: cached[queue_id].frame,
                qid: QID,
                desc: queue_state[queue_id].head,
                tag_value: cached[queue_id].tag_value
            },
            head: cached[queue_id].head,
            cells: cached[queue_id].cells,
            length: cached[queue_id].length,
            original_ecn: cached[queue_id].original_ecn,
            mark_request: cached[queue_id].mark_request
        };

`ifdef TM_QUEUE_ASSERTIONS
        queue_depth_active: assert property (@(posedge clk) disable iff (!rst_n)
            active[queue_id] == (depth[queue_id] != '0));

        queue_depth_capacity: assert property (@(posedge clk) disable iff (!rst_n)
            append && !remove |-> depth[queue_id] < desc_count_t'(N_DESC));

        queue_endpoints: assert property (@(posedge clk) disable iff (!rst_n)
            active[queue_id] |->
                ((queue_state[queue_id].head == queue_state[queue_id].tail) ==
                 (depth[queue_id] == desc_count_t'(1))));
`endif
    end

`ifdef TM_QUEUE_ASSERTIONS
    logic [N_DESC-1:0] queued_desc, released_heads;

    always_comb begin
        released_heads = '0;
        for (int egress = 0; egress < N_TX; egress++) begin
            if (pop[egress])
                released_heads[selected_head[egress]] = 1'b1;
        end
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            queued_desc <= '0;
        else
            queued_desc <= (queued_desc & ~released_heads) |
                           (publish ? (N_DESC'(1) << publication.owner.desc) : '0);
    end

    queue_publication_fresh: assert property (@(posedge clk) disable iff (!rst_n)
        publish |-> !queued_desc[publication.owner.desc]);

    queue_publication_fields: assert property (@(posedge clk) disable iff (!rst_n)
        publish |-> (publication.length >= 16'(tm_multi_fixed::MIN_FRAME_BYTES) &&
                     publication.length <= 16'(MAX_FRAME_BYTES) &&
                     int'(publication.cells) == (int'(publication.length) + 63) / 64 &&
                     (!publication.mark_request ||
                      publication.original_ecn inside {2'b01, 2'b10})));

    queue_global_append: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot0(append_link));

    for (genvar egress = 0; egress < N_TX; egress++) begin : g_lookup_checks
        wire refill = pop[egress] && depth[selected_qid[egress]] > desc_count_t'(1);

        queue_live_successor: assert property (@(posedge clk) disable iff (!rst_n)
            refill |-> queued_desc[successor[egress]] &&
                       successor[egress] != selected_head[egress]);

        queue_link_read_write_disjoint: assert property (@(posedge clk) disable iff (!rst_n)
            refill && append_link[publication_qid] && publication_egress == tx_id_t'(egress)
            |-> selected_head[egress] != queue_state[publication_qid].tail);

        queue_metadata_read_write_disjoint: assert property (@(posedge clk) disable iff (!rst_n)
            refill && publish |-> successor[egress] != publication.owner.desc);
    end
`endif
endmodule
