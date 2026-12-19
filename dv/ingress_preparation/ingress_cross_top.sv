module ingress_cross_top #(parameter bit PRODUCTION = 0);
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_oracle_pkg::*;
    import ingress_coverage_pkg::*;
    import ingress_live_fixture_pkg::*;

    ingress_coverage_registry gate;

    typedef bit hit_set_t[string];
    hit_set_t directed_hits, random_hits;
    int profile, width_ports;
    int snapshots[2];

    task automatic cover_hit(bit random_suite, string family, string key);
        string bin_name;
        bin_name = {family, " ", key};
        gate.observe(random_suite, "BASELINE", bin_name);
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
            cover_hit(random_suite, "prefix_resources",
                      $sformatf("%0d,%0d,%0b,%0d,%0b,%0d,%0b,%0b", code, j,
                                edge_record.old.pool.free_desc != 0,
                                room_state(decision, int'(edge_record.old.pool.unreserved)),
                                d != 0, room_state(decision, u), cell_return, desc_return));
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
                if (increment_shared < 0)
                    increment_shared = 0;
                shared_after = u - protected_now - increment_shared;
                product = int'(edge_record.policy.alpha[qid]) * shared_after;
                cover_hit(random_suite, "dynamic",
                          $sformatf("%0b,%0b,%0d,%0d,%0d,%0d", prior < minimum,
                                    prior + int'(decision.demand) > minimum,
                                    int'(edge_record.policy.alpha[qid]),
                                    shared_after < 0 ? -1 : int'(shared_after > 0),
                                    increment_shared == 0 || shared_after < 0 ? 2 :
                                    int'(product % 256 != 0), code));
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
            if (edge_record.status_ready_write[p] != 0)
                cover_hit(random_suite, "status_completion",
                          $sformatf("%0d,%0d,%0b,%0b", edge_record.old.status_depth[p],
                                    $countones(edge_record.status_ready_write[p]),
                                    edge_record.status_insert[p], edge_record.status_pop[p]));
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
            for (int p = 0; p <= width_ports; p++) begin
                if (edge_record.pool_return[p].present && edge_record.pool_return[p].qid == qid &&
                    (p < width_ports ? edge_record.pool_return[p].has_cell :
                     edge_record.pool_return[p].done))
                    affected |= 2;
            end
            h = int'(edge_record.old.pool.held[qid]);
            threshold = int'(edge_record.policy.threshold[qid]);
            threshold_relation = h < threshold ? 0 : h == threshold ? 1 : 2;
            cover_hit(random_suite, "ecn",
                      $sformatf("%0d,%0d,%0d,%0b", edge_record.publication.original_ecn,
                                threshold_relation, affected, edge_record.publication.mark));
        end
    endtask

    `include "ingress_cross_samples.svh"
    `include "ingress_structural_coverage.svh"
    `include "ingress_payload_responder.svh"
    `include "ingress_overlap_coverage.svh"

    typedef struct packed {
        bit live_cell;
        int unsigned descriptor, valid_bytes;
        logic [15:0] tag_value;
        logic [511:0] word;
    } checked_cell_t;

    typedef struct packed {
        bit pending, completed;
        int phase, assigned, prefix_choice;
    } abort_observation_t;

    task automatic sample_abort_lifetime(edge_t e, bit random_suite,
                                         ref int bytes_in[PORTS],
                                         ref int lengths[PORTS],
                                         ref abort_observation_t pending[PORTS]);
        for (int p = 0; p < width_ports; p++) begin
            if (e.first[p]) begin
                bytes_in[p] = 0;
                lengths[p] = int'(e.popped[p].metadata.length);
            end
            if (e.abort_mark[p].present) begin
                pending[p].pending = 1;
                pending[p].completed = 0;
                pending[p].phase = e.first[p] ? 0 : bytes_in[p] >= lengths[p] - 8 ? 3 :
                                   bytes_in[p] % 64 == 0 ? 2 : 1;
                pending[p].assigned = int'(e.abort_mark[p].assigned_cells);
                if (pending[p].assigned > 1)
                    pending[p].assigned = 2;
                pending[p].prefix_choice = 0;
                if (e.write_grant.present && e.write_grant.ingress_port == p &&
                    e.write_grant.descriptor == e.abort_mark[p].descriptor)
                    pending[p].prefix_choice = e.write_grant.canceled ? 1 : 2;
            end
            if (e.assembly_write[p])
                bytes_in[p] += $countones(e.popped[p].beat.keep);
            if (pending[p].pending) begin
                bit completion, drained;
                completion = e.cleanup_grant && e.cleanup_ingress == p && e.cleanup.done;
                drained = !e.settled.draining[p];
                if ((completion || pending[p].completed) && drained) begin
                    int order;
                    order = pending[p].completed ? 2 : e.old.draining[p] ? 1 : 0;
                    cover_hit(random_suite, "abort_lifetime",
                              $sformatf("%0d,%0d,%0d,%0d", pending[p].phase,
                                        pending[p].assigned, pending[p].prefix_choice, order));
                    pending[p] = '0;
                end else if (completion)
                    pending[p].completed = 1;
            end
        end
    endtask

    task automatic sample_cell_reuse(edge_t e, bit random_suite, string reset_phase, reset_phases_t phases,
                                      ref int lengths[DESCS], ref logic [15:0] tags[DESCS],
                                      ref checked_cell_t cells_live[CELLS],
                                      ref checked_cell_t cells_before_reset[CELLS]);
        for (int j = 0; j < width_ports; j++) begin
            if (e.reserve[j].present) begin
                lengths[e.reserve[j].descriptor] = int'(e.decision[j].header.length);
                tags[e.reserve[j].descriptor] = e.decision[j].header.tag_value;
            end
        end
        if (e.ram_write.present) begin
            checked_cell_t fresh, former;
            int a, d, useful;
            bit changed;
            a = int'(e.ram_write.address);
            d = int'(e.write_grant.descriptor);
            useful = lengths[d] - 64 * int'(e.write_grant.position);
            fresh = '{1, d, useful < 64 ? useful : 64, tags[d], e.ram_write.data};
            former = cells_before_reset[a];
            if (former.live_cell && former.descriptor == fresh.descriptor &&
                former.tag_value == fresh.tag_value) begin
                for (int b = 0; b < 64; b++)
                    if (b < fresh.valid_bytes && b < former.valid_bytes &&
                        fresh.word[b*8+:8] != former.word[b*8+:8])
                        changed = 1;
                if (changed) begin
                    cover_hit(random_suite, "reset_reuse", "identity_changed_bytes");
                    cover_hit(random_suite, "reset_phase_reuse", reset_phase);
                    for (int phase = RESET_CAPTURE; phase < RESET_PHASE_COUNT; phase++)
                        if (phases[phase])
                            gate.observe(random_suite, EPOCH, key("reuse", phase));
                end
            end
            cells_live[a] = fresh;
        end
        for (int p = 0; p <= width_ports; p++)
            if (e.pool_return[p].has_cell)
                cells_live[e.pool_return[p].cell_id] = '0;
    endtask

    task automatic scan(string trace, bit random_suite);
        ingress_oracle reference;
        edge_t edge_record;
        state_t last_settled;
        string line, alarm, reset_phase;
        int input_file, count;
        cross_history history;
        reset_phases_t phases;
        int bytes_in[PORTS], lengths_in[PORTS], lengths[DESCS];
        logic [15:0] tags[DESCS];
        abort_observation_t pending_abort[PORTS];
        checked_cell_t cells_live[CELLS], cells_before_reset[CELLS];
        input_file = $fopen(trace, "r");
        if (input_file == 0)
            $fatal(1, "Cannot open trace %s", trace);
        reference = new(profile);
        history = new;
        while ($fgets(line, input_file) != 0) begin
            if ($sscanf(line, "%h", edge_record) != 1)
                $fatal(1, "Invalid trace record in %s", trace);
            alarm = reference.observe(edge_record);
            if (alarm != "")
                $fatal(1, "Coverage replay rejected %s edge %0d, %s", trace, edge_record.pre_edge, alarm);
            if (edge_record.reset_assertion) begin
                phases = interrupted_phases(last_settled, history);
                sample_interrupted_drains(last_settled, random_suite, history);
                history = new;
                reset_phase = $sformatf("%0b,%0b,%0b,%0b,%0b,%0b",
                    last_settled.publication_pending, |last_settled.capture_depth,
                    phases[RESET_STAGE], |last_settled.status_depth,
                    |last_settled.draining, |last_settled.cleanup_pending);
                cover_hit(random_suite, "reset_phase", reset_phase);
                cells_before_reset = cells_live;
                cells_live = '{default:'0};
                pending_abort = '{default:'0};
                bytes_in = '{default:0};
                lengths_in = '{default:0};
                lengths = '{default:0};
                tags = '{default:'0};
            end
            sample_checked(edge_record, random_suite);
            if (edge_record.rst_n && edge_record.old.initialized && edge_record.old.running) begin
                sample_admission_cross(edge_record, random_suite);
                sample_capacity_cross(edge_record, random_suite, history);
                sample_completion_cross(edge_record, random_suite, history);
                sample_framing_cross(edge_record, random_suite, history);
                sample_write_ecn_cross(edge_record, random_suite, history);
                sample_abort_lifetime(edge_record, random_suite, bytes_in, lengths_in, pending_abort);
                sample_cell_reuse(edge_record, random_suite, reset_phase, phases, lengths, tags,
                                  cells_live, cells_before_reset);
            end else
                history.prior_return = 0;
            last_settled = edge_record.settled;
            count++;
        end
        $fclose(input_file);
        if (count == 0 || reference.finish() != "")
            $fatal(1, "Empty trace or incomplete shutdown in %s", trace);
        snapshots[random_suite]++;
    endtask

    initial begin : run_coverage
        string list_path, trace, line, hit, report_path;
        int trace_list, kind, combined, random_increment, report_fd, misses;
        if (!$value$plusargs("profile=%d", profile) || !$value$plusargs("report=%s", report_path))
            $fatal(1, "Select profile and coverage report");
        report_fd = $fopen(report_path, "w");
        if (report_fd == 0)
            $fatal(1, "Cannot write coverage report %s", report_path);
        gate = new(profile);
        width_ports = profile == SMALL ? 2 : 4;
        if ($test$plusargs("registry_only")) begin
            void'(gate.report(report_fd, 0));
            $fclose(report_fd);
            $finish;
            disable run_coverage;
        end
        if (!PRODUCTION) begin
            qualify_sealed_capacity();
            qualify_committed_overlaps();
        end
        if ($test$plusargs("structural_only")) begin
            $fclose(report_fd);
            $finish;
            disable run_coverage;
        end
        if (!$value$plusargs("list=%s", list_path))
            $fatal(1, "Select component trace list");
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
        foreach (directed_hits[hit]) begin
            $display("DIRECTED %s", hit);
            combined++;
        end
        foreach (random_hits[hit]) begin
            $display("RANDOM %s", hit);
            if (directed_hits.exists(hit) == 0) begin
                combined++;
                random_increment++;
            end
        end
        $display("TM18_COMPONENT_HIT_COUNTS profile=%0d directed_traces=%0d random_traces=%0d directed=%0d random=%0d random_increment=%0d combined=%0d",
                 profile, snapshots[0], snapshots[1], directed_hits.num(), random_hits.num(), random_increment, combined);
        misses = gate.report(report_fd, 1);
        $fclose(report_fd);
        if (PRODUCTION)
            $display("TM20_FROZEN_CROSS_COMPARISON missing=%0d", misses);
        else if (misses != 0)
            $display("TM18_FULL_CROSS_FAIL mandatory component coverage incomplete (%0d missing)", misses);
        else
            $display("TM18_FULL_CROSS_PASS");
        $finish;
    end
endmodule
