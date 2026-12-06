class queue_scoreboard extends uvm_subscriber #(edge_t);
    `uvm_component_utils(queue_scoreboard)
    queue_model model;
    string fault;
    bit fault_seen;
    int sample_count = 0;
    int trace_out = 0, trace_in = 0;
    int publications = 0, dispatches = 0, refills = 0, live_resets = 0;
    bit empty_offer, singleton, multi_entry, near_full, back_to_back, repeated_tag;
    bit all_lanes, high_only, stall, reused_after_reset;
    queue_publication_t prior_publication;
    bit [N_DESC-1:0] reset_descriptors;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        model = new;
    endfunction

    function void build_phase(uvm_phase phase);
        string filename;
        void'($value$plusargs("fault=%s", fault));
        if ($value$plusargs("observed_out=%s", filename)) begin
            trace_out = $fopen(filename, "w");
            if (trace_out == 0) `uvm_fatal("REPLAY", "Cannot open observed output")
        end
        if ($value$plusargs("observed_in=%s", filename)) begin
            trace_in = $fopen(filename, "r");
            if (trace_in == 0) `uvm_fatal("REPLAY", "Cannot open observed input")
        end
    endfunction

    function string compare_edge(edge_t sample, frames_t expected, bit [N_TX-1:0] refill);
        queue_publication_t wanted_publication = '0;
        if (sample.pins.rst_n && sample.pins.publication.present)
            wanted_publication = sample.pins.publication;
        if (sample.published !== wanted_publication)
            return "PUBLICATION";

        foreach (expected[e]) begin
            queue_dispatch_t wanted_dispatch = '0;
            if (expected[e].present)
                wanted_dispatch = '{1'b1, expected[e].qid, expected[e].desc};
            if (!expected[e].present && (sample.dispatched[e].present || sample.binding[e].present))
                return sample.pins.select_head[e].present ? "BYPASS" : "STALL_COMMIT";
            if (expected[e].present && (!sample.dispatched[e].present || !sample.binding[e].present))
                return e == N_TX-1 ? "DROPPED_HIGH_LANE" : "DISPATCH";
            if (sample.dispatched[e] !== wanted_dispatch)
                return "DISPATCH_RECORD";
            if (sample.binding[e] !== expected[e])
                return "OWNERSHIP";
        end

        foreach (sample.heads[q]) begin
            int count = model.fifo[q].size();
            if (sample.active[q] !== (count != 0))
                return "ACTIVE_DRIFT";
            if (sample.depth[q] !== desc_count_t'(count))
                return "LOST_EXCHANGE";
            if (sample.heads[q].present !== (count != 0))
                return "HEAD_VALID";
            if (count == 0)
                continue;
            if (sample.heads[q].desc !== model.fifo[q][0].desc ||
                sample.heads[q].metadata !== model.fifo[q][0].metadata) begin
                if (refill[q/N_CLASS] &&
                    int'(sample.pins.select_head[q/N_CLASS].traffic_class) == q % N_CLASS)
                    return "WRONG_SUCCESSOR";
                return "STALE_METADATA";
            end
        end
        return "";
    endfunction

    function void cover_edge(edge_t sample, int old_depth, frames_t expected);
        queue_publication_t publication = sample.published;
        bit [N_TX-1:0] committed = '0;
        int publication_lane = int'(publication.qid) / N_CLASS;
        bit exchange = publication.present && expected[publication_lane].present &&
            expected[publication_lane].qid == publication.qid;

        foreach (expected[e]) committed[e] = expected[e].present;
        all_lanes |= &committed;
        high_only |= committed == (N_TX'(1) << (N_TX-1));
        stall |= sample.pins.rst_n && (|sample.active) &&
                 sample.pins.select_head == '0 && committed == '0;
        if (publication.present) begin
            empty_offer |= old_depth == 0 &&
                           sample.pins.select_head[publication_lane].present &&
                           int'(sample.pins.select_head[publication_lane].traffic_class) ==
                               int'(publication.qid) % N_CLASS;
            singleton |= exchange && old_depth == 1;
            multi_entry |= exchange && old_depth > 1;
            near_full |= exchange && old_depth == N_DESC-1;
            back_to_back |= prior_publication.present;
            repeated_tag |= prior_publication.present &&
                            prior_publication.metadata.tag_value == publication.metadata.tag_value &&
                            prior_publication.desc != publication.desc;
            reused_after_reset |= reset_descriptors[publication.desc];
        end
        prior_publication = publication;
    endfunction

    function void write(edge_t sample);
        frames_t expected;
        bit [N_TX-1:0] refill;
        string diagnosis;
        edge_t saved;
        int old_depth = model.fifo[sample.pins.publication.qid].size();

        sample_count++;
        if (!sample.pins.rst_n && !model.empty()) begin
            live_resets++;
            foreach (model.fifo[q])
                foreach (model.fifo[q][i])
                    reset_descriptors[model.fifo[q][i].desc] = 1;
            foreach (model.transmitting[id])
                if (model.transmitting[id].present)
                    reset_descriptors[id] = 1;
        end
        model.advance(sample.pins, expected, refill);
        diagnosis = compare_edge(sample, expected, refill);
        if (diagnosis != "") begin
            if (diagnosis != fault || fault_seen)
                `uvm_fatal(diagnosis, $sformatf("Unexpected detector at edge %0d", sample_count))
            fault_seen = 1;
            `uvm_info(diagnosis, $sformatf("Expected detector at edge %0d", sample_count), UVM_LOW)
        end
        cover_edge(sample, old_depth, expected);
        publications += int'(sample.published.present);
        // Count valid lanes independently of packed metadata bits.
        foreach (expected[e]) dispatches += int'(expected[e].present);
        refills += $countones(refill);

        if (trace_out != 0) $fdisplay(trace_out, "%h", sample);
        if (trace_in != 0 && ($fscanf(trace_in, "%h", saved) != 1 || saved !== sample))
            `uvm_fatal("REPLAY", $sformatf("Observed edge %0d differs", sample_count))
    endfunction

    function void finish(int driven);
        edge_t surplus;
        if (sample_count != driven || !model.empty())
            `uvm_fatal("DRAIN", "Missing samples or residual queue/TX ownership")
        if (fault != "" && !fault_seen)
            `uvm_fatal("MISSING_DETECTOR", fault)
        if (trace_in != 0 && $fscanf(trace_in, "%h", surplus) == 1)
            `uvm_fatal("REPLAY", "Extra observed edge in sealed trace")
        if (trace_in != 0) $fclose(trace_in);
        if (trace_out != 0) $fclose(trace_out);
        if (!(empty_offer && singleton && multi_entry && near_full && back_to_back && repeated_tag &&
              all_lanes && high_only && stall && reused_after_reset))
            `uvm_fatal("WITNESS", "A required publication, binding or reset witness is missing")
        `uvm_info("QUEUE_UVM_COMPLETE",
            $sformatf("edges=%0d publications=%0d bindings=%0d refills=%0d live_resets=%0d",
                      sample_count, publications, dispatches, refills, live_resets), UVM_LOW)
    endfunction
endclass
