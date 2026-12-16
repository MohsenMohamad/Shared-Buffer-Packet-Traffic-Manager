module ingress_cross_top;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_oracle_pkg::*;

    typedef bit hit_set_t[string];
    hit_set_t directed_hits, random_hits;
    int profile, width_ports;
    int snapshots[2];

    task automatic cover_hit(bit random_suite, string family, string key);
        string bin_name;
        bin_name = {family, " ", key};
        if (random_suite)
            random_hits[bin_name] = 1;
        else
            directed_hits[bin_name] = 1;
    endtask

    function automatic int room_state(decision_t decision, int available);
        if (decision.demand == 0)
            return 2;
        return int'(available >= decision.demand);
    endfunction

    task automatic sample_checked(edge_t edge_record, bit random_suite);
        int u, d, decisions, return_count, affected;
        bit cell_return, desc_return;
        logic [QUEUES-1:0][10:0] held;
        if (!edge_record.rst_n || !edge_record.old.initialized || !edge_record.old.running)
            return;
        u = int'(edge_record.old.pool.unreserved);
        d = int'(edge_record.old.pool.free_desc);
        held = edge_record.old.pool.held;
        for (int p = 0; p <= width_ports; p++) begin
            cell_return |= edge_record.pool_return[p].has_cell;
            desc_return |= edge_record.pool_return[p].done;
            return_count += int'(edge_record.pool_return[p].present);
        end
        for (int j = 0; j < width_ports; j++)
            decisions += int'(edge_record.decision[j].present);
        for (int j = 0; j < width_ports; j++) begin
            decision_t decision;
            int code;
            decision = edge_record.decision[j];
            if (!decision.present)
                continue;
            code = decision.result == 0 ? 0 : int'(decision.reason);
            cover_hit(random_suite, "admission",
                      $sformatf("%0d,%0d,%0d,%0b,%0b", code, d != 0, room_state(decision, u),
                                cell_return, desc_return));
            cover_hit(random_suite, "rotation",
                      $sformatf("%0d,%0d,%0d,%0d", edge_record.old.admit_cursor,
                                j, code, decisions > 1));
            if (edge_record.policy.dynamic_policy && decision.route_valid && decision.demand != 0) begin
                int qid, minimum, prior, protected_now, increment_shared, shared_after, product;
                qid = int'(decision.qid);
                minimum = int'(edge_record.policy.minimum[qid]);
                prior = int'(held[qid]);
                protected_now = 0;
                for (int q = 0; q < width_ports * CLASS_COUNT; q++)
                    if (edge_record.policy.minimum[q] > held[q])
                        protected_now += int'(edge_record.policy.minimum[q]) - int'(held[q]);
                increment_shared = prior + int'(decision.demand) - minimum;
                if (prior > minimum)
                    increment_shared -= prior - minimum;
                if (increment_shared > 0) begin
                    shared_after = u - protected_now - increment_shared;
                    product = int'(edge_record.policy.alpha[qid]) * shared_after;
                    cover_hit(random_suite, "dynamic",
                              $sformatf("%0d,%0d,%0d,%0d", prior < minimum,
                                        int'(edge_record.policy.alpha[qid]),
                                        shared_after < 0 ? 2 : int'(product % 256 != 0), code));
                end
            end
            if (edge_record.reserve[j].present) begin
                u -= int'(edge_record.reserve[j].cells);
                held[edge_record.reserve[j].qid] += 11'(edge_record.reserve[j].cells);
                d--;
            end
        end
        for (int p = 0; p < width_ports; p++) begin
            if (edge_record.offered[p].valid || edge_record.pop[p])
                cover_hit(random_suite, "capture",
                          $sformatf("%0d,%0b,%0b,%0b", edge_record.old.capture_depth[p],
                                    edge_record.capture[p], edge_record.pop[p], edge_record.ready[p]));
            if (edge_record.assembly_write[p] ||
                (edge_record.write_grant.present && edge_record.write_grant.ingress_port == p))
                cover_hit(random_suite, "staging",
                          $sformatf("%0d,%0b,%0b", edge_record.old.stage_depth[p],
                                    edge_record.assembly_write[p], edge_record.write_accept &&
                                    edge_record.write_grant.ingress_port == p));
            if (edge_record.status_insert[p] || edge_record.status_pop[p])
                cover_hit(random_suite, "status",
                          $sformatf("%0d,%0b,%0b,%0b", edge_record.old.status_depth[p],
                                    edge_record.status_insert[p], edge_record.status_pop[p],
                                    (edge_record.status_insert[p] && edge_record.old.status_tail[p] == 7) ||
                                    (edge_record.status_pop[p] && edge_record.old.status_head[p] == 7)));
            if (edge_record.abort_mark[p].present)
                cover_hit(random_suite, "abort_mark",
                          $sformatf("%0b,%0d,%0b,%0b", edge_record.first[p],
                                    edge_record.abort_mark[p].assigned_cells > 1 ? 2 :
                                    edge_record.abort_mark[p].assigned_cells,
                                    edge_record.settled.draining[p], edge_record.write_grant.canceled));
        end
        if (edge_record.cleanup_grant)
            cover_hit(random_suite, "cleanup", $sformatf("%0b,%0b,%0b,%0b",
                edge_record.cleanup.has_cell, edge_record.cleanup.done,
                edge_record.old.draining[edge_record.cleanup_ingress],
                edge_record.settled.draining[edge_record.cleanup_ingress]));
        if (edge_record.ram_write.present || edge_record.publication.present || return_count != 0)
            cover_hit(random_suite, "resource_overlap",
                      $sformatf("%0b,%0b,%0d,%0b", edge_record.ram_write.present,
                                edge_record.publication.present, return_count, edge_record.cleanup.present));
        if (edge_record.publication.present) begin
            int qid, threshold_relation, h, threshold;
            qid = int'(edge_record.publication.qid);
            affected = 0;
            for (int j = 0; j < width_ports; j++)
                if (edge_record.reserve[j].present && edge_record.reserve[j].qid == qid)
                    affected |= 1;
            for (int p = 0; p <= width_ports; p++)
                if (edge_record.pool_return[p].present && edge_record.pool_return[p].qid == qid)
                    affected |= 2;
            h = int'(edge_record.old.pool.held[qid]);
            threshold = int'(edge_record.policy.threshold[qid]);
            threshold_relation = h < threshold ? 0 : h == threshold ? 1 : 2;
            cover_hit(random_suite, "ecn",
                      $sformatf("%0d,%0d,%0d,%0b", edge_record.publication.original_ecn,
                                threshold_relation, affected, edge_record.publication.mark));
        end
    endtask

    task automatic scan(string trace, bit random_suite);
        ingress_oracle reference;
        edge_t edge_record;
        state_t last_settled;
        string line, alarm;
        int input_file, count;
        input_file = $fopen(trace, "r");
        if (input_file == 0)
            $fatal(1, "Cannot open trace %s", trace);
        reference = new(profile);
        while ($fgets(line, input_file) != 0) begin
            if ($sscanf(line, "%h", edge_record) != 1)
                $fatal(1, "Invalid trace record in %s", trace);
            alarm = reference.observe(edge_record);
            if (alarm != "")
                $fatal(1, "Coverage replay rejected %s edge %0d, %s", trace, edge_record.pre_edge, alarm);
            if (edge_record.reset_assertion) begin
                cover_hit(random_suite, "reset_phase",
                          $sformatf("%0b,%0b,%0b,%0b,%0b,%0b",
                                    last_settled.publication_pending, |last_settled.capture_depth,
                                    |last_settled.stage_depth, |last_settled.status_depth,
                                    |last_settled.draining, |last_settled.cleanup_pending));
            end
            sample_checked(edge_record, random_suite);
            last_settled = edge_record.settled;
            count++;
        end
        $fclose(input_file);
        if (count == 0 || reference.finish() != "")
            $fatal(1, "Empty trace or incomplete shutdown in %s", trace);
        snapshots[random_suite]++;
    endtask

    initial begin
        string list_path, trace, line, key;
        int trace_list, kind, combined, random_only;
        if (!$value$plusargs("list=%s", list_path) || !$value$plusargs("profile=%d", profile))
            $fatal(1, "Select profile and trace list");
        width_ports = profile == SMALL ? 2 : 4;
        trace_list = $fopen(list_path, "r");
        if (trace_list == 0)
            $fatal(1, "Cannot open coverage input list");
        while ($fgets(line, trace_list) != 0) begin
            if ($sscanf(line, "%d %s", kind, trace) != 2 || !(kind inside {0, 1}))
                $fatal(1, "Invalid coverage trace entry");
            scan(trace, kind == 1);
        end
        $fclose(trace_list);
        if (snapshots[0] == 0 || snapshots[1] == 0)
            $fatal(1, "Both directed and random positive traces are required");
        foreach (directed_hits[key]) begin
            $display("DIRECTED %s", key);
            combined++;
        end
        foreach (random_hits[key]) begin
            $display("RANDOM %s", key);
            if (directed_hits.exists(key) == 0) begin
                combined++;
                random_only++;
            end
        end
        $display("TM18_COMPONENT_HIT_COUNTS profile=%0d directed_traces=%0d random_traces=%0d directed=%0d random=%0d random_only=%0d combined=%0d",
                 profile, snapshots[0], snapshots[1], directed_hits.num(), random_hits.num(), random_only, combined);
        $finish;
    end
endmodule
