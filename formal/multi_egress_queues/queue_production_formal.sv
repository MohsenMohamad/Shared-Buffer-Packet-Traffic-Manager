// Each live descriptor has an ordinal in an abstract FIFO. Removing the
// oldest descriptor decreases every remaining ordinal in that FIFO by one.
module queue_production_formal
    import queue_types::*;
#(
    parameter bit CHECK_METADATA = 0,
    parameter bit CAPACITY_COVER = 0,
    parameter int INDUCT_GROUP = -1,
    parameter int META_BITS = $bits(frame_id_t) + $bits(tm_multi_fixed::opaque_tag_t) +
                             $bits(cell_id_t) + $bits(cell_count_t) + 16 + 2 + 1,
    parameter int WITNESS_BITS = $clog2(META_BITS)
) (
    input logic clk,
    input logic reset_n,
    input publication_t publication,
    input tm_queue_pkg::selection_t [N_TX-1:0] select_head,
    input logic [WITNESS_BITS-1:0] metadata_bit
);
    typedef logic [META_BITS-1:0] metadata_bits_t;

    publication_t published;
    dispatches_t dispatched;
    publication_t [N_TX-1:0] binding_record;
    publication_t [N_Q-1:0] head;
    desc_count_t [N_Q-1:0] depth;
    logic [N_Q-1:0] active;

    tm_queues #(.PROFILE(PROFILE)) dut (
        .clk, .rst_n(reset_n), .publication, .select_head, .published, .dispatched,
        .binding(binding_record), .head, .active, .depth
    );

    localparam int VIEWS = 0, LINKS = 1, PORTS = 2, METADATA = 3;
    logic history = INDUCT_GROUP >= 0;
    logic inductive_edge = 0;
    always @(posedge clk) inductive_edge <= 1;
    logic [WITNESS_BITS-1:0] old_metadata_bit;
    logic [N_DESC-1:0] live;
    if (INDUCT_GROUP < 0) initial live = '0;
    qid_t [N_DESC-1:0] route;
    desc_count_t [N_DESC-1:0] ordinal;
    logic [N_DESC-1:0] expected_metadata;
    desc_count_t [N_Q-1:0] size;
    logic [N_Q-1:0] removing;
    logic reached_capacity = 0;
    logic drained_capacity = 0;
    logic [N_DESC-1:0] capacity_ids = '0;

    // Each step job assumes the entire invariant in its arbitrary old
    // state and proves one part in the next. The reset run proves the base.
    function automatic void invariant(logic predicate, int group_id);
        if (INDUCT_GROUP < 0)
            assert (predicate);
        else if (!inductive_edge)
            assume (predicate);
        else if (group_id == INDUCT_GROUP)
            assert (predicate);
    endfunction

    function automatic metadata_bits_t payload(publication_t record);
        return {record.owner.frame, record.owner.tag_value, record.head, record.cells,
                record.length, record.original_ecn, record.mark_request};
    endfunction

    for (genvar q = 0; q < N_Q; q++) begin : g_queue
        localparam int EGRESS = q / N_CLASS;
        localparam int CLASS = q % N_CLASS;
        logic [N_DESC-1:0] resident;
        logic [N_DESC-1:0] head_position, tail_position;
        assign size[q] = desc_count_t'($countones(resident));
        assign removing[q] = select_head[EGRESS].present &&
                             select_head[EGRESS].traffic_class == class_id_t'(CLASS) &&
                             size[q] != 0;
        for (genvar id = 0; id < N_DESC; id++) begin : g_end
            assign resident[id] = live[id] && route[id] == qid_t'(q);
            assign head_position[id] = resident[id] && ordinal[id] == 0;
            assign tail_position[id] = resident[id] && ordinal[id] == size[q] - desc_count_t'(1);
            always @(posedge clk) begin
                if (history && reset_n && live[id] && route[id] == qid_t'(q)) begin
                    invariant(ordinal[id] < size[q], VIEWS);
                    if (ordinal[id] == 0) begin
                        invariant(head[q].owner.desc == desc_id_t'(id), VIEWS);
                        invariant(head[q].owner.qid == qid_t'(q), VIEWS);
                        if (CHECK_METADATA) begin
                            automatic metadata_bits_t data = payload(head[q]);
                            invariant(data[metadata_bit] == expected_metadata[id], METADATA);
                        end
                    end
                    if (ordinal[id] == size[q] - desc_count_t'(1))
                        invariant(dut.queue_state[q].tail == desc_id_t'(id), VIEWS);
                end
            end
        end
        // Depth is the cardinality of the independent old ownership set.
        always @(posedge clk) begin
            if (history && reset_n) begin
                invariant((|head_position) == (size[q] != 0), VIEWS);
                invariant((|tail_position) == (size[q] != 0), VIEWS);
                invariant(depth[q] == size[q], VIEWS);
                invariant(size[q] <= desc_count_t'(N_DESC), VIEWS);
                invariant(head[q].present == (size[q] != 0), VIEWS);
                invariant(active[q] == (size[q] != 0), VIEWS);
            end
            if (history && !reset_n) begin
                invariant(!active[q], VIEWS);
                invariant(!head[q].present, VIEWS);
                invariant(depth[q] == 0, VIEWS);
            end
        end
    end

    // An occupied position has one descriptor across the whole geometry.
    // The adjacency assertions strengthen the FIFO invariant for induction.
    for (genvar id = 0; id < N_DESC; id++) begin : g_descriptor
        for (genvar other = 0; other < N_DESC; other++) begin : g_pair
            if (id != other) begin : g_distinct
                for (genvar lane = 0; lane < N_TX; lane++) begin : g_bank
                    always @(posedge clk) begin
                        if (history && reset_n && live[id] && live[other] &&
                            route[id] == route[other] && int'(route[id]) / N_CLASS == lane) begin
                            invariant(ordinal[id] != ordinal[other], LINKS);
                            if (int'(ordinal[other]) == int'(ordinal[id]) + 1)
                                invariant(dut.links.g_bank[lane].next_link[id] == desc_id_t'(other), LINKS);
                        end
                    end
                end
            end
        end
        if (CHECK_METADATA) begin : g_metadata
            wire [META_BITS-1:0] stored = dut.head_cache.metadata[id];
            always @(posedge clk)
                if (history && reset_n && live[id])
                    invariant(stored[metadata_bit] == expected_metadata[id], METADATA);
        end
    end

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_dispatch
        qid_t chosen;
        assign chosen = {tx_id_t'(lane), select_head[lane].traffic_class};

        always @(posedge clk) begin
            if (history && reset_n) begin
                invariant(dispatched[lane].present == removing[chosen], PORTS);
                invariant(binding_record[lane].present == removing[chosen], PORTS);
                if (removing[chosen]) begin
                    invariant(dispatched[lane].owner.desc == head[chosen].owner.desc, PORTS);
                    invariant(dispatched[lane].owner.qid == chosen, PORTS);
                    invariant(binding_record[lane].owner.desc == head[chosen].owner.desc, PORTS);
                    invariant(binding_record[lane].owner.qid == chosen, PORTS);
                    if (CHECK_METADATA) begin
                        invariant(binding_record[lane] == head[chosen], METADATA);
                        invariant(dispatched[lane].owner == binding_record[lane].owner, METADATA);
                        invariant(dispatched[lane].length == binding_record[lane].length, METADATA);
                    end
                end
            end
            if (!reset_n) begin
                invariant(!dispatched[lane].present, PORTS);
                invariant(!binding_record[lane].present, PORTS);
            end
        end
    end

    if (CAPACITY_COVER) begin : g_capacity_schedule
        localparam int FILL_START = 14;
        localparam int PUBLICATION_INTERVAL = 8;
        localparam int DRAIN_START = FILL_START + PUBLICATION_INTERVAL * N_DESC;
        localparam int RETIRE_WINDOW = 12;
        localparam int DRAIN_ROUNDS = N_DESC / N_TX;
        localparam int REUSE = DRAIN_START + RETIRE_WINDOW * DRAIN_ROUNDS;
        int unsigned step = 0;
        always @(posedge clk) begin
            step <= step + 1;
            assume (reset_n == (step >= 2));
            // Alternate receiving ports with time for capture, assembly,
            // final write and publication before either port is used again.
            if (step >= FILL_START && step < DRAIN_START &&
                (step - FILL_START) % PUBLICATION_INTERVAL == 0) begin
                automatic int fill_id = int'((step - FILL_START) / PUBLICATION_INTERVAL);
                assume (publication.owner.frame.source == rx_id_t'(fill_id % N_RX));
                assume (publication.present);
                assume (publication.owner.desc == desc_id_t'(fill_id));
                assume (publication.owner.qid == qid_t'((fill_id % N_TX) * N_CLASS));
            end else begin
                assume (publication.present == (step == REUSE));
                if (publication.present) assume (publication.owner.desc == 0);
            end
            if (publication.present) begin
                assume (publication.length == 60 && publication.cells == 1);
                assume (!publication.mark_request);
            end
            // Two one-cell frames can be read on consecutive edges and
            // serialized on separate egresses before the next binding round.
            for (int lane = 0; lane < N_TX; lane++) begin
                assume (select_head[lane].present ==
                        (step >= DRAIN_START && step < REUSE &&
                         (step - DRAIN_START) % RETIRE_WINDOW == 0));
                assume (select_head[lane].traffic_class == 0);
            end
        end
    end

    always @(posedge clk) begin
        automatic int qid = int'(publication.owner.qid);
        automatic int id = int'(publication.owner.desc);
        automatic metadata_bits_t data = payload(publication);
        if (!history) assume (!reset_n);
        history <= 1;
        if (CHECK_METADATA) begin
            assume (int'(metadata_bit) < META_BITS);
            if (history) assume (metadata_bit == old_metadata_bit);
            old_metadata_bit <= metadata_bit;
        end

        if (!reset_n) begin
            invariant(!published.present, PORTS);
            if (!CAPACITY_COVER) c_live_reset: cover (history && live != '0);
            live <= '0;
            reached_capacity <= 0;
            drained_capacity <= 0;
            capacity_ids <= '0;
        end else begin
            invariant(published.present == publication.present, PORTS);
            if (publication.present) begin
                // Publication has an old RX owner, which cannot also be queued.
                assume (!live[id]);
                invariant(published == publication, PORTS);
            end
            if (CAPACITY_COVER) begin
                c_capacity_drain_reuse: cover (drained_capacity && publication.present && capacity_ids[id]);
            end else begin
                c_empty_publication: cover (publication.present && size[qid] == 0 &&
                    select_head[qid / N_CLASS].present &&
                    select_head[qid / N_CLASS].traffic_class == class_id_t'(qid % N_CLASS));
                c_singleton_exchange: cover (publication.present && size[qid] == 1 && removing[qid]);
                c_multi_exchange: cover (publication.present && size[qid] > 1 && removing[qid]);
                c_concurrent_dispatch: cover (publication.present && $countones(removing) >= 2);
                c_all_ids_queued: cover (&live);
            end
            if (&live) begin
                reached_capacity <= 1;
                capacity_ids <= live;
            end
            if (reached_capacity && live == '0) drained_capacity <= 1;

            for (int old_id = 0; old_id < N_DESC; old_id++) begin
                if (live[old_id] && removing[route[old_id]]) begin
                    if (ordinal[old_id] == 0)
                        live[old_id] <= 0;
                    else
                        ordinal[old_id] <= ordinal[old_id] - desc_count_t'(1);
                end
            end
            if (publication.present) begin
                live[id] <= 1;
                route[id] <= publication.owner.qid;
                ordinal[id] <= size[qid] - desc_count_t'(removing[qid]);
                if (CHECK_METADATA) expected_metadata[id] <= data[metadata_bit];
            end
        end
    end
endmodule
