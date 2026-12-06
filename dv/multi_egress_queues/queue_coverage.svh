class queue_coverage;
    localparam int MASKS = 1 << N_TX;
    local bit exchange[3][3][MASKS];
    local bit dispatch_only[MASKS];
    local bit identity[3][3];
    local bit metadata[8];
    local bit queue_popped[N_Q];
    local bit reset_live_seen;
    local bit saturation_seen;
    local bit near_full_exchange_seen;
    local bit empty_attempt_seen;
    local bit cleanup_seen;

    covergroup edges with function sample(int old_depth, int relation, bit [N_TX-1:0] lanes);
        option.per_instance = 1;
        depth_class: coverpoint old_depth { bins empty = {0}; bins singleton = {1}; bins multiple = {2}; }
        overlap: coverpoint relation { bins publication = {0}; bins same_qid = {1}; bins different_qid = {2}; }
        physical_mask: coverpoint lanes {
            bins idle = {0};
            bins dispatched[] = {[1:MASKS-1]};
        }
        publication_cross: cross depth_class, overlap, physical_mask {
            ignore_bins no_dispatch = binsof(overlap) intersect {1, 2} && binsof(physical_mask.idle);
            ignore_bins no_overlap = binsof(overlap.publication) && binsof(physical_mask.dispatched);
            ignore_bins empty_bypass = binsof(depth_class.empty) && binsof(overlap.same_qid);
        }
    endgroup

    covergroup ownership with function sample(int id_class, int reuse, int ecn_mark);
        option.per_instance = 1;
        physical_id: coverpoint id_class { bins zero = {0}; bins middle = {1}; bins highest = {2}; }
        reuse_kind: coverpoint reuse { bins fresh = {0}; bins same_epoch = {1}; bins new_epoch = {2}; }
        identity_cross: cross physical_id, reuse_kind;
        publisher_metadata: coverpoint ecn_mark { bins legal[] = {0, 2, 3, 4, 5, 6}; }
    endgroup

    function new();
        edges = new;
        ownership = new;
    endfunction

    // Enumerate the same legal cross space so missing bins cause an HDL
    // verdict on every supported profile, independent of coverage exporter.
    function void sample(observed_t edge_sample, int depth_class, int relation, int reuse, int old_total);
        selections_t dispatched = '0;
        publication_t publication = edge_sample.events.publication;
        foreach (edge_sample.events.dispatch[lane])
            dispatched[lane] = {edge_sample.events.dispatch[lane].present,
                                edge_sample.events.dispatch[lane].owner.qid};
        sample_checked(edge_sample.selected, dispatched, publication.present, publication.owner.qid,
                       publication.owner.desc, int'({publication.original_ecn, publication.mark_request}),
                       edge_sample.events.cleanup.present && edge_sample.events.cleanup.done,
                       depth_class, relation, reuse, old_total);
    endfunction

    function void sample_checked(selections_t selected, selections_t dispatched, bit published,
                                 qid_t qid, desc_id_t desc, int ecn_mark, bit cleaned,
                                 int depth_class, int relation, int reuse, int old_total);
        bit [N_TX-1:0] lanes = '0;
        foreach (dispatched[lane]) begin
            if (dispatched[lane].valid) begin
                lanes[lane] = 1;
                queue_popped[dispatched[lane].qid] = 1;
            end
        end
        if (old_total == N_DESC) saturation_seen = 1;
        if (cleaned) cleanup_seen = 1;
        if (published) begin
            int id_class = desc == 0 ? 0 : (desc == desc_id_t'(N_DESC-1) ? 2 : 1);
            selection_t selection = selected[lane_of(qid)];
            if (old_total == N_DESC-1 && relation == 1) near_full_exchange_seen = 1;
            if (depth_class == 0 && selection.valid && selection.qid == qid)
                empty_attempt_seen = 1;
            exchange[depth_class][relation][lanes] = 1;
            identity[id_class][reuse] = 1;
            metadata[ecn_mark] = 1;
            edges.sample(depth_class, relation, lanes);
            ownership.sample(id_class, reuse, ecn_mark);
        end else begin
            dispatch_only[lanes] = 1;
        end
    endfunction

    function void reset_with_live_queue();
        reset_live_seen = 1;
    endfunction

    function bit complete();
        int hit = 0;
        int required = 0;
        foreach (exchange[depth_class, relation, mask]) begin
            if ((relation == 0 && mask == 0) || (mask != 0 &&
                (relation == 2 || (relation == 1 && depth_class != 0)))) begin
                required++;
                if (exchange[depth_class][relation][mask]) hit++;
                else $display("QUEUE_MISSING overlap depth=%0d relation=%0d mask=%0h",
                              depth_class, relation, mask);
            end
        end
        foreach (dispatch_only[mask]) begin
            required++;
            if (dispatch_only[mask]) hit++;
            else $display("QUEUE_MISSING no_publication mask=%0h", mask);
        end
        foreach (identity[id_class, reuse]) begin
            required++;
            if (identity[id_class][reuse]) hit++;
            else $display("QUEUE_MISSING id_class=%0d reuse=%0d", id_class, reuse);
        end
        foreach (metadata[code]) begin
            if (code inside {0, 2, 3, 4, 5, 6}) begin
                required++;
                if (metadata[code]) hit++;
                else $display("QUEUE_MISSING metadata=%0d", code);
            end
        end
        foreach (queue_popped[qid]) begin
            required++;
            if (queue_popped[qid]) hit++;
            else $display("QUEUE_MISSING qid=%0d", qid);
        end
        required += 5;
        if (reset_live_seen) hit++;
        else $display("QUEUE_MISSING reset_with_live_queue");
        if (saturation_seen) hit++;
        else $display("QUEUE_MISSING descriptor_saturation");
        if (near_full_exchange_seen) hit++;
        else $display("QUEUE_MISSING near_full_exchange");
        if (empty_attempt_seen) hit++;
        else $display("QUEUE_MISSING empty_publication_attempt");
        if (cleanup_seen) hit++;
        else $display("QUEUE_MISSING cleanup_return");
        $display("QUEUE_REQUIRED_BINS %0d/%0d", hit, required);
        return hit == required;
    endfunction
endclass
