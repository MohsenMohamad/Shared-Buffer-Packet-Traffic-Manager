// Each randomized epoch samples a credit-event combination without
// replacement. Independently vary the caller lanes, queue, and useful bytes.
class ingress_ecn_plan extends uvm_object;
    randc bit [8:0] combination;
    rand int unsigned publisher, abort_source, egress, traffic_class;
    rand bit [15:0] tag_seed;
    rand bit [31:0] payload_seed;
    int ports;

    constraint legal_plan {
        combination < 384;
        publisher < ports;
        abort_source < ports;
        abort_source != publisher;
        egress < ports;
        traffic_class < CLASS_COUNT;
    }

    function new(string name = "ingress_ecn_plan");
        super.new(name);
    endfunction
endclass

class ingress_targeted_workload extends ingress_workload;
    virtual ingress_trace_if observed;
    virtual ingress_packet_observe_if physical_sink;
    int active_seen;

    function new(string name = "ingress_targeted_workload");
        super.new(name);
    endfunction

    task sample_edge(bit [PORTS-1:0] retire = '0, bit run_enabled = 1);
        drive(1, run_enabled, 0, retire);
        if (observed.pins.old.running)
            active_seen++;
        for (int p = 0; p < ports; p++)
            if (offers[p].valid && !accepted[p])
                $fatal(1, "Scheduled state-targeted source did not capture ingress %0d edge %0d",
                       p, observed.pins.pre_edge);
    endtask

    function automatic ingress_t wire_word(int length, int beat, ingress_ecn_plan plan,
                                          int frame_index, bit [1:0] codepoint, int qid = -1);
        ingress_t offered;
        offered.valid = 1;
        offered.metadata = '{16'(length), 8'(plan.egress), 8'(plan.traffic_class),
                             plan.tag_seed ^ 16'(frame_index), codepoint};
        if (qid >= 0) begin
            offered.metadata.destination = 8'(qid / CLASS_COUNT);
            offered.metadata.traffic_class = 8'(qid % CLASS_COUNT);
        end
        for (int b = 0; b < 8; b++) begin
            offered.beat.data[8*b+:8] = 8'(plan.payload_seed >> (8 * (b % 4))) ^
                                         8'(frame_index + 11 * beat + 17 * b);
            offered.beat.keep[b] = beat * 8 + b < length;
        end
        offered.beat.last = beat * 8 + 8 >= length;
        return offered;
    endfunction

    task send_tail(int lane, int first_beat, int length, ingress_ecn_plan plan,
                   int frame_index, bit [1:0] codepoint, int qid = -1);
        for (int b = first_beat; b < (length + 7) / 8; b++) begin
            offers[lane] = wire_word(length, b, plan, frame_index, codepoint, qid);
            sample_edge();
        end
        offers[lane] = '0;
    endtask

    task wait_old_owner(int qid, logic [15:0] tag, bit arm_return = 1);
        for (int cycle = 0; cycle < 16; cycle++) begin
            sample_edge();
            if (observed.pins.publication.present && int'(observed.pins.publication.qid) == qid &&
                observed.pins.publication.tag_value == tag) begin
                if (physical_sink != null && arm_return)
                    arm_cell_return(qid / CLASS_COUNT, tag, 1);
                return;
            end
        end
        $fatal(1, "ECN setup did not publish the planned TX owner");
    endtask

    // The component fixture can return any old cell on the requested
    // edge. Production must accept the earlier seven physical beats first.
    task arm_cell_return(int lane, logic [15:0] tag, bit packet_final);
        int accepted_beats = 0;
        bit [PORTS-1:0] ready;
        for (int cycle = 0; cycle < 128; cycle++) begin
            ready = '0;
            ready[lane] = accepted_beats < 7;
            sample_edge(ready);
            if (!physical_sink.pins.egress[lane].valid)
                continue;
            if (physical_sink.pins.egress_ready[lane] != ready[lane] ||
                physical_sink.pins.egress[lane].metadata.tag_value != tag ||
                physical_sink.pins.egress[lane].beat.last != (accepted_beats == 7 && packet_final))
                $fatal(1, "Physical return setup observed unexpected readiness, frame or beat");
            if (accepted_beats == 7)
                return;
            accepted_beats++;
        end
        $fatal(1, "Physical return setup did not reach the held cell-final beat");
    endtask

    task begin_targets();
        offers = '0;
        current_policy = defaults();
        drive(0, 0, 1, '0);
        repeat (2)
            drive(0, 0, 0, '0);
        drive(1, 0, 0, '0);
    endtask

    task stop_when_drained(int bound);
        bit [PORTS-1:0] all_retire;
        all_retire = 4'b1111 >> (PORTS - ports);
        for (int tick = 0; tick < bound; tick++) begin
            sample_edge(all_retire);
            if (idle_seen) begin
                sample_edge('0, 0);
                return;
            end
        end
        $fatal(1, "State-targeted epoch did not drain");
    endtask

    function int populated_drain_bound();
        // Physical egress serializes eight beats per cell. Allow two
        // additional edges per cell and the final idle transition.
        return (physical_sink != null ? 10 : 2)*capacity + 32;
    endfunction
endclass

class ingress_ecn_sequence extends ingress_targeted_workload;
    function new(string name = "ingress_ecn_sequence");
        super.new(name);
    endfunction

    task target_epoch(ingress_ecn_plan plan);
        int codepoint, enabled, relation, cleanup_mode, same_grant, tx_return;
        int encoded, qid, old_credit, finishing, first_abort_beat, abort_length;
        int cleanup_reservation, target_queue_delta, actual_delta;
        bit [PORTS-1:0] final_ready;
        edge_t actual;
        encoded = int'(plan.combination);
        cleanup_mode = encoded % 4;
        encoded /= 4;
        tx_return = encoded % 2;
        encoded /= 2;
        same_grant = encoded % 2;
        encoded /= 2;
        relation = encoded % 3;
        encoded /= 3;
        enabled = encoded % 2;
        codepoint = encoded / 2;
        qid = CLASS_COUNT * int'(plan.egress) + int'(plan.traffic_class);
        cleanup_reservation = cleanup_mode == 0 ? 0 : cleanup_mode == 1 ? 1 : 3;
        old_credit = 2 + cleanup_reservation;
        current_policy = defaults();
        current_policy.ecn_enable[qid] = enabled != 0;
        current_policy.threshold[qid] = 11'(old_credit + 1 - relation);
        offers = '0;
        sample_edge();

        // Keep an older one-cell packet published. Its physical return can
        // be independently armed on the later target publication edge.
        send_tail(int'(plan.publisher), 0, 60, plan, 1, 0);
        wait_old_owner(qid, plan.tag_seed ^ 16'd1);
        first_abort_beat = cleanup_mode == 3 ? 16 : cleanup_mode == 2 ? 8 : 0;
        abort_length = cleanup_mode >= 2 ? 192 : 60;
        for (int tick = 1; tick <= 19; tick++) begin
            offers = '0;
            if (tick inside {[10:17]})
                offers[plan.publisher] = wire_word(60, tick-10, plan, 2, 2'(codepoint));
            // Close the abort prefix before the good frame's registered
            // final write. The first reclaim lands on its publication.
            if (tick >= 17-first_abort_beat && tick < 17)
                offers[plan.abort_source] = wire_word(abort_length,
                    tick-(17-first_abort_beat), plan, 3, 0);
            if (tick == 18 && cleanup_mode != 0) begin
                offers[plan.abort_source] = wire_word(abort_length, first_abort_beat, plan, 3, 0);
                offers[plan.abort_source].beat.keep = 0;
                offers[plan.abort_source].beat.last = 1;
            end
            if (tick == 19 && same_grant != 0)
                offers[plan.publisher] = wire_word(60, 0, plan, 4, 0);
            sample_edge();
        end
        if (!observed.pins.final_record.present ||
            observed.pins.final_record.tag_value != (plan.tag_seed ^ 16'd2) ||
            observed.pins.abort_mark[plan.abort_source].present != (cleanup_mode != 0))
            $fatal(1, "ECN target did not establish its final-write/abort prehistory");
        offers = '0;
        final_ready = '0;
        final_ready[plan.egress] = tx_return != 0;
        sample_edge(final_ready);
        actual = observed.pins;
        finishing = (cleanup_mode == 1 || cleanup_mode == 2) ? cleanup_reservation : 0;
        target_queue_delta = same_grant - tx_return - finishing;
        actual_delta = int'(observed.settled.pool.held[qid]) - int'(actual.old.pool.held[qid]);
        if (!actual.publication.present || int'(actual.publication.qid) != qid ||
            int'(actual.old.pool.held[qid]) != old_credit ||
            actual.publication.original_ecn != 2'(codepoint) ||
            actual.reserve[0].present != (same_grant != 0) ||
            (actual.reserve[0].present && int'(actual.reserve[0].qid) != qid) ||
            actual.pool_return[plan.egress].has_cell != (tx_return != 0) ||
            (actual.pool_return[plan.egress].has_cell && int'(actual.pool_return[plan.egress].qid) != qid) ||
            actual.cleanup.present != (cleanup_mode != 0) ||
            actual.cleanup.has_cell != (cleanup_mode >= 2) ||
            actual.cleanup.done != (finishing != 0) || actual_delta != target_queue_delta)
            $fatal(1, "ECN epoch missed its checked event combination %0d at edge %0d",
                   plan.combination, actual.pre_edge);
        if (same_grant != 0)
            send_tail(int'(plan.publisher), 1, 60, plan, 4, 0);
        stop_when_drained(32);
    endtask

    task body();
        ingress_ecn_plan plan;
        bit random_run;
        int limit;
        plan = new;
        plan.ports = ports;
        random_run = workload_name == "targeted_ecn_random";
        limit = 384;
        // A diagnostic still requires the exact sampled trigger and drain.
        // It does not enter the registered positive coverage cohort.
        if ($value$plusargs("ecn_probe=%d", limit)) begin
            if (limit <= 0 || limit > 384)
                $fatal(1, "Invalid focused ECN extent");
            active_budget = 0;
        end
        begin_targets();
        for (int i = 0; i < limit; i++) begin
            if (random_run) begin
                if (plan.randomize() != 1)
                    $fatal(1, "Could not solve legal ECN epoch dimensions");
            end else begin
                plan.combination = 9'(i);
                plan.publisher = 0;
                plan.abort_source = 1;
                plan.egress = 0;
                plan.traffic_class = 0;
                plan.tag_seed = 16'h7ea1;
                plan.payload_seed = 32'hb973ff21;
            end
            target_epoch(plan);
        end
        if (active_seen < active_budget)
            $fatal(1, "Targeted ECN workload fell below its active-edge budget");
        $display("TM18_TARGETED_ECN epochs=%0d independent_random=%0b active=%0d",
                 limit, random_run, active_seen);
    endtask
endclass
