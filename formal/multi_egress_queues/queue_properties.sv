// Instantiate with the small profile and provide concrete pre/post observations
// when the production queue control boundary is available.
module queue_properties
    import tm_multi_fixed::*;
    import queue_types::*;
(
    input logic clk,
    input logic reset_n,
    input epoch_t epoch,
    input caller_t caller,
    input queue_views_t pre_update,
    input edge_batch_t observed,
    input queue_views_t post_update,
    input logic [N_Q-1:0] post_tail_valid,
    input desc_id_t [N_Q-1:0] post_tail_id
);
    publication_t fifo[N_Q][N_DESC];
    int unsigned depth[N_Q];
    phase_t owner_phase[N_DESC];
    owner_t owner[N_DESC];
    int unsigned remaining[N_DESC];
    logic [N_DESC-1:0] returned_ids;
    logic [1:0] reset_edges = 0;
    logic running = 0;
    logic previous_edge = 0;
    epoch_t live_epoch;

    initial begin
        assert (N_RX == 2 && N_TX == 2 && N_Q == 8 && N_DESC == 8);
    end

    task automatic check_view(queue_view_t view, logic active, int qid);
        assert (int'(view.depth) == depth[qid]);
        assert (active == (depth[qid] != 0));
        assert (view.head.present == (depth[qid] != 0));
        if (depth[qid] != 0) assert (view.head == fifo[qid][0]);
    endtask

    always @(posedge clk) begin
        automatic int total_queued = 0;
        automatic int nonempty_queues = 0;
        automatic int total_credit = 0;
        automatic int pub_qid = int'(caller.publication.owner.qid);
        automatic int pub_id = int'(caller.publication.owner.desc);
        automatic int pub_depth = 0;
        automatic logic [N_TX-1:0] pop_mask = '0;
        automatic desc_id_t [N_TX-1:0] pop_id = '0;
        automatic logic same_queue_pop = 0;
        if (!previous_edge) assume (!reset_n);
        previous_edge = 1;
        for (int qid = 0; qid < N_Q; qid++) total_queued += depth[qid];
        if (!reset_n) begin
            cover (running && total_queued != 0);
            running = 0;
            if (reset_edges < 2) reset_edges++;
            returned_ids = '0;
            for (int qid = 0; qid < N_Q; qid++) begin
                depth[qid] = 0;
                check_view(post_update.queue_state[qid], post_update.active[qid], qid);
            end
            for (int id = 0; id < N_DESC; id++) begin
                owner_phase[id] = FREE;
                remaining[id] = 0;
            end
            assert (!observed.present && post_tail_valid == 0);
        end else begin
            if (!running) begin
                assume (reset_edges >= 2);
                live_epoch = epoch;
            end
            assume (epoch == live_epoch);
            running = 1;
            reset_edges = 0;
            assert (observed.present && observed.epoch == epoch);
            assert (observed.publication.present == caller.publication.present);
            if (caller.publication.present) assert (observed.publication == caller.publication);

            for (int qid = 0; qid < N_Q; qid++) begin
                check_view(pre_update.queue_state[qid], pre_update.active[qid], qid);
                if (depth[qid] != 0) nonempty_queues++;
            end
            for (int id = 0; id < N_DESC; id++) total_credit += remaining[id];
            pub_depth = int'(depth[pub_qid]);

            // These assumptions constrain only the separate caller inputs and
            // the abstract caller state, never the candidate dispatch results.
            if (caller.admission.present) begin
                automatic int id = int'(caller.admission.desc);
                assume (caller.admission.result == GRANT && caller.admission.qid_valid);
                assume (caller.admission.frame.epoch == epoch && owner_phase[id] == FREE);
                assume (caller.admission.requested > 0);
                assume (total_credit + int'(caller.admission.requested) <= N_CELL);
            end
            if (caller.publication.present) begin
                assume (owner_phase[pub_id] == RECEIVING && owner[pub_id] == caller.publication.owner);
                assume (int'(caller.publication.cells) == remaining[pub_id]);
                assume (int'(caller.publication.length) >= MIN_FRAME_BYTES &&
                        int'(caller.publication.length) <= MAX_FRAME_BYTES);
                assume ((int'(caller.publication.length) + 63) / 64 == remaining[pub_id]);
            end
            if (caller.cleanup.present) begin
                automatic int id = int'(caller.cleanup.owner.desc);
                assume (owner_phase[id] == ABORTING && owner[id] == caller.cleanup.owner);
                if (caller.cleanup.done) assume (int'(caller.cleanup.released) == remaining[id]);
            end
            for (int lane = 0; lane < N_TX; lane++) begin
                automatic int qid = int'(caller.selected[lane].qid);
                automatic dispatch_t expected = '0;
                if (caller.tx_retire[lane].present) begin
                    automatic owner_t retired = caller.tx_retire[lane].owner;
                    automatic int id = int'(retired.desc);
                    assume (owner_phase[id] == TRANSMITTING && owner[id] == retired);
                    assume (lane_of(retired.qid) == lane && remaining[id] > 0);
                end
                if (caller.selected[lane].valid) begin
                    assume (lane_of(caller.selected[lane].qid) == lane);
                    if (depth[qid] != 0) begin
                        expected = {1'b1, fifo[qid][0].owner, fifo[qid][0].length};
                        pop_mask[lane] = 1;
                        pop_id[lane] = fifo[qid][0].owner.desc;
                        assert (owner_phase[pop_id[lane]] == QUEUED);
                        if (caller.publication.present && qid == pub_qid) same_queue_pop = 1;
                    end
                end
                // FP-ORDER compares each dispatch against the old abstract list.
                assert (observed.dispatch[lane].present == expected.present);
                if (expected.present) assert (observed.dispatch[lane] == expected);
            end

            cover (nonempty_queues >= 2);
            cover (caller.publication.present && pub_depth == 0 &&
                   caller.selected[lane_of(caller.publication.owner.qid)].valid &&
                   caller.selected[lane_of(caller.publication.owner.qid)].qid ==
                       caller.publication.owner.qid);
            cover (same_queue_pop && pub_depth == 1);
            cover (same_queue_pop && pub_depth >= 2);
            cover (caller.publication.present && &pop_mask);
            cover (caller.publication.present && pop_mask == N_TX'(1 << (N_TX-1)));
            cover (total_queued == N_DESC);
            cover (total_queued == N_DESC-1 && same_queue_pop && caller.publication.present);

            for (int lane = 0; lane < N_TX; lane++) begin
                if (caller.tx_retire[lane].present) begin
                    automatic int id = int'(caller.tx_retire[lane].owner.desc);
                    remaining[id] = remaining[id] - 1;
                    if (remaining[id] == 0) begin
                        owner_phase[id] = FREE;
                        returned_ids[id] = 1;
                    end
                end
                if (pop_mask[lane]) begin
                    automatic int qid = int'(caller.selected[lane].qid);
                    for (int position = 0; position < N_DESC-1; position++)
                        if (position + 1 < depth[qid]) fifo[qid][position] = fifo[qid][position+1];
                    depth[qid] = depth[qid] - 1;
                    owner_phase[pop_id[lane]] = TRANSMITTING;
                end
            end
            if (caller.cleanup.present && caller.cleanup.done) begin
                automatic int id = int'(caller.cleanup.owner.desc);
                remaining[id] = 0;
                owner_phase[id] = FREE;
                returned_ids[id] = 1;
            end
            if (caller.admission.present) begin
                automatic int id = int'(caller.admission.desc);
                cover (returned_ids[id]);
                returned_ids[id] = 0;
                owner_phase[id] = RECEIVING;
                owner[id] = {caller.admission.frame, caller.admission.qid, caller.admission.desc,
                             caller.admission.metadata.tag_value};
                remaining[id] = int'(caller.admission.requested);
            end
            if (caller.abort_mark.present) begin
                automatic int id = int'(caller.abort_mark.owner.desc);
                assume (owner_phase[id] == RECEIVING && owner[id] == caller.abort_mark.owner);
                assume (int'(caller.abort_mark.reserved) == remaining[id]);
                assume (!caller.publication.present || pub_id != id);
                owner_phase[id] = ABORTING;
            end
            if (caller.publication.present) begin
                assert (depth[pub_qid] < N_DESC);
                fifo[pub_qid][depth[pub_qid]] = caller.publication;
                depth[pub_qid] = depth[pub_qid] + 1;
                owner_phase[pub_id] = QUEUED;
            end

            // FP-QUEUE checks the same edge's merged state, including the tail.
            for (int qid = 0; qid < N_Q; qid++) begin
                check_view(post_update.queue_state[qid], post_update.active[qid], qid);
                assert (post_tail_valid[qid] == (depth[qid] != 0));
                if (depth[qid] != 0)
                    assert (post_tail_id[qid] == fifo[qid][depth[qid]-1].owner.desc);
            end
        end
    end
endmodule
