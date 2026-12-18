class ingress_overlap_plan extends ingress_ecn_plan;
    randc bit [5:0] overlap;
    rand int unsigned write_lane;
    constraint overlap_inputs {
        overlap < 40;
        write_lane < ports;
        write_lane != publisher;
        if (ports > 2) write_lane != abort_source;
    }

    function new(string name = "ingress_overlap_plan");
        super.new(name);
    endfunction
endclass

class ingress_overlap_sequence extends ingress_targeted_workload;
    int checked_overlaps;

    function new(string name = "ingress_overlap_sequence");
        super.new(name);
    endfunction

    task overlap_epoch(ingress_overlap_plan plan, bit publish, bit write_cell, bit reclaim, int tx_count);
        int publisher, writer, abort_source, qid;
        bit [PORTS-1:0] retire;
        edge_t actual;
        publisher = int'(plan.publisher);
        writer = int'(plan.write_lane);
        abort_source = int'(plan.abort_source);
        if (ports == 2 && reclaim && write_cell)
            writer = publisher;
        qid = CLASS_COUNT*int'(plan.egress) + int'(plan.traffic_class);
        current_policy = defaults();
        sample_edge();
        for (int p = 0; p < ports; p++) begin
            int old_queue = p*CLASS_COUNT + int'(plan.traffic_class);
            send_tail((publisher+p) % ports, 0, 60, plan, p+1, 0, old_queue);
            wait_old_owner(old_queue, plan.tag_seed ^ 16'(p+1));
        end
        for (int tick = 1; tick <= 19; tick++) begin
            offers = '0;
            if (publish && tick inside {[10:17]})
                offers[publisher] = wire_word(60, tick-10, plan, 10, 0, qid);
            if (write_cell && tick inside {[11:18]})
                offers[writer] = wire_word(60, tick-11, plan, 11, 0, qid);
            if (reclaim && tick inside {[9:16]})
                offers[abort_source] = wire_word(128, tick-9, plan, 12, 0, qid);
            if (reclaim && tick == 18) begin
                offers[abort_source] = wire_word(128, 8, plan, 12, 0, qid);
                offers[abort_source].beat.keep = 0;
                offers[abort_source].beat.last = 1;
            end
            sample_edge();
        end
        offers = '0;
        retire = '0;
        for (int p = 0; p < tx_count; p++)
            retire[(p+int'(plan.egress)) % ports] = 1;
        sample_edge(retire);
        actual = observed.pins;
        if (actual.publication.present != publish || actual.ram_write.present != write_cell ||
            actual.cleanup.has_cell != reclaim || (reclaim && !actual.cleanup.done) ||
            (publish && actual.publication.tag_value != (plan.tag_seed ^ 16'd10)))
            $fatal(1, "Planned write/publication/cleanup overlap did not trigger");
        for (int p = 0; p < ports; p++) begin
            if (actual.pool_return[p].has_cell != retire[p] || actual.pool_return[p].done != retire[p])
                $fatal(1, "Planned overlap missed physical retirement lane %0d", p);
        end
        stop_when_drained(48);
        checked_overlaps++;
    endtask

    task body();
        ingress_overlap_plan plan;
        bit random_run;
        plan = new;
        plan.ports = ports;
        random_run = workload_name == "targeted_overlap_random";
        active_budget = 512;
        begin_targets();
        for (int i = 0; i < 40; i++) begin
            int tx_count;
            bit publish, write_cell, reclaim;
            if (random_run) begin
                if (plan.randomize() != 1)
                    $fatal(1, "Could not solve live overlap event lanes");
            end else begin
                plan.overlap = 6'(i);
                plan.publisher = 0;
                plan.write_lane = 1;
                plan.abort_source = ports-1;
                plan.egress = 0;
                plan.traffic_class = 0;
                plan.tag_seed = 16'hd781;
                plan.payload_seed = 32'h58af2114;
            end
            publish = plan.overlap[0];
            write_cell = plan.overlap[1];
            reclaim = plan.overlap[2];
            tx_count = int'(plan.overlap) / 8;
            if (tx_count <= ports && (publish || write_cell || reclaim || tx_count != 0) &&
                !(ports == 2 && publish && write_cell && reclaim))
                overlap_epoch(plan, publish, write_cell, reclaim, tx_count);
        end
        if (checked_overlaps != (ports == 2 ? 20 : 39) || active_seen < active_budget)
            $fatal(1, "Did not check every admitted overlap schedule and its drain");
        $display("TM18_TARGETED_OVERLAP epochs=%0d independent_random=%0b active=%0d",
                 checked_overlaps, random_run, active_seen);
    endtask
endclass
