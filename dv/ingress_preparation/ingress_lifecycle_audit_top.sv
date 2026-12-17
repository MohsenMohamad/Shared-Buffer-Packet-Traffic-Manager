module ingress_lifecycle_audit_top;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_coverage_pkg::*;
    import ingress_oracle_pkg::*;
    import ingress_live_fixture_pkg::*;

    class premature_credit_model extends ingress_oracle;
        function new(int profile);
            super.new(profile);
        endfunction

        virtual function void verify_cleanup(edge_t e, int winner, input int aborting[PORTS],
                                             ref bit [PORTS-1:0][7:0] touched);
            super.verify_cleanup(e, winner, aborting, touched);
            if (winner >= 0 && e.cleanup.present && e.cleanup.has_cell && !e.cleanup.done)
                owner[e.cleanup.descriptor].retired++;
        endfunction
    endclass

    class publication_reset_plan;
        rand int ingress_lane, kept_egress, return_egress, tail_lane, gap;
        rand bit [15:0] tag;
        rand bit [7:0] salt;
        int ports;
        constraint distinct_owners {
            ingress_lane inside {[0:ports-1]};
            tail_lane inside {[0:ports-1]};
            kept_egress inside {[0:ports-1]};
            return_egress inside {[0:ports-1]};
            kept_egress != return_egress;
            gap inside {[0:7]};
        }
    endclass

    ingress_live_fixture producer;
    ingress_oracle monitor;
    policy_t policy;
    ingress_t [PORTS-1:0] offered;
    edge_t pins;
    int profile, lanes, trace_fd, replay_fd, record_count;
    int partial_bytes[PORTS];
    int old_address, old_descriptor;
    logic [511:0] old_word;
    string fault;
    bit caught_fault;
    return_t previous_cleanup;

    function automatic string perturb();
        case (fault)
            "early_service": if (pins.pre_edge == 5 && pins.capture[0] && !pins.pop[0]) begin
                pins.pop[0] = 1;
                pins.popped[0] = offered[0];
                return "SERVICE";
            end
            "late_service": if (pins.pre_edge == 6 && pins.pop[0]) begin
                pins.pop[0] = 0;
                return "SERVICE";
            end
            "missing_ram": if (pins.pre_edge == 14 && pins.ram_write.present) begin
                pins.ram_write.present = 0;
                return "WRITE_PRESENCE";
            end
            "phantom_append": if (pins.pre_edge == 14 && pins.ram_write.present && !pins.link_append.present) begin
                pins.link_append = '{1, pins.write_id, pins.write_id};
                return "LINK_PRESENCE";
            end
            "omitted_append": if (pins.pre_edge == 34 && pins.link_append.present) begin
                pins.link_append.present = 0;
                return "LINK_PRESENCE";
            end
            "early_cleanup": if (pins.pre_edge == 26 && pins.abort_mark[0].present && !pins.cleanup_grant) begin
                pins.cleanup_grant = 1;
                return "CLEANUP_GRANT";
            end
            "omitted_credit": if (pins.pre_edge == 27 && pins.cleanup.done && pins.cleanup.released != 0) begin
                pins.cleanup.released = 0;
                pins.pool_return[lanes].released = 0;
                return "CLEANUP_ACTION";
            end
            "duplicate_release": if (pins.pre_edge == 28 && previous_cleanup.done && !pins.cleanup.present) begin
                pins.cleanup = previous_cleanup;
                pins.pool_return[lanes] = previous_cleanup;
                return "CLEANUP_ACTION";
            end
            "wrong_reclaim_delta": if (pins.pre_edge == 35 && pins.cleanup.has_cell && !pins.cleanup.done)
                return "SETTLED_POOL";
            default: begin end
        endcase
        return "";
    endfunction

    task automatic step(bit rst_n = 1, bit assertion = 0, bit run = 1,
                        bit [PORTS-1:0] retirement = '0);
        string alarm, expected;
        pins = producer.advance(rst_n, assertion, run, policy, offered, retirement);
        expected = perturb();
        previous_cleanup = pins.cleanup;
        if (trace_fd != 0)
            $fdisplay(trace_fd, "%h", pins);
        record_count++;
        if (replay_fd != 0) begin
            edge_t expected_pins;
            if ($fscanf(replay_fd, "%h", expected_pins) != 1 || pins !== expected_pins)
                $fatal(1, "Lifecycle raw replay differed at edge %0d", pins.pre_edge);
        end
        if (!caught_fault) begin
            alarm = monitor.observe(pins);
            if (alarm != expected)
                $fatal(1, "Lifecycle audit alarm %s expected %s at edge %0d", alarm, expected, pins.pre_edge);
            if (expected != "") begin
                caught_fault = 1;
                $display("TM18_LIFECYCLE_DETECTOR fault=%s alarm=%s edge=%0d",
                         fault, alarm, pins.pre_edge);
            end
        end
        for (int p = 0; p < lanes; p++) begin
            if (!rst_n || pins.assembly_close[p] || pins.abort_mark[p].present)
                partial_bytes[p] = 0;
            else if (pins.assembly_write[p])
                partial_bytes[p] += $countones(pins.popped[p].beat.keep);
            if (pins.offered[p].valid && !pins.capture[p])
                $fatal(1, "Audit source did not capture lane %0d edge %0d", p, pins.pre_edge);
        end
    endtask

    task automatic start_epoch();
        offered = '0;
        step(0, 1, 0);
        repeat (2)
            step(0, 0, 0);
        step(1, 0, 0);
        step();
    endtask

    function automatic ingress_t word(int length, int index, int salt);
        ingress_t beat;
        beat.valid = 1;
        beat.metadata = '{16'(length), 8'd0, 8'd0, 16'h3165, 2'd0};
        for (int b = 0; b < 8; b++) begin
            beat.beat.data[8*b+:8] = 8'(index * 13 + b + salt);
            beat.beat.keep[b] = index * 8 + b < length;
        end
        beat.beat.last = index * 8 + 8 >= length;
        return beat;
    endfunction

    task automatic publish_owner(int salt, bit reused, int lane = 0, int egress = 0,
                                 logic [15:0] tag_value = 16'h3165, bit save_identity = 1);
        for (int b = 0; b < 8; b++) begin
            offered[lane] = word(60, b, salt);
            offered[lane].metadata.destination = 8'(egress);
            offered[lane].metadata.tag_value = tag_value;
            step();
        end
        offered = '0;
        for (int tick = 0; tick < 8; tick++) begin
            step();
            if (pins.ram_write.present) begin
                if (reused) begin
                    if (old_address != int'(pins.ram_write.address) ||
                        old_descriptor != int'(pins.write_grant.descriptor) ||
                        old_word[479:0] == pins.ram_write.data[479:0])
                        $fatal(1, "Reset did not lead to the required physical identity and byte change");
                    $display("TM18_AUDIT_REUSE descriptor=%0d address=%0d edge=%0d",
                             old_descriptor, old_address, pins.pre_edge);
                end else if (save_identity) begin
                    old_address = int'(pins.ram_write.address);
                    old_descriptor = int'(pins.write_grant.descriptor);
                    old_word = pins.ram_write.data;
                end
            end
            if (pins.publication.present && pins.publication.tag_value == tag_value)
                return;
        end
        $fatal(1, "Audit owner was not published");
    endtask

    task automatic drain();
        bit [PORTS-1:0] retire;
        retire = lanes == 2 ? 4'b0011 : 4'b1111;
        offered = '0;
        repeat (48) begin
            step(1, 0, 1, retire);
            if (caught_fault ? producer.idle() : monitor.finish() == "")
                return;
        end
        $fatal(1, "Lifecycle audit did not drain");
    endtask

    task automatic audit_storage(string scenario);
        bit want_partial, want_completed;
        bit [PORTS-1:0] sampled_partial;
        int target_lane, competitor, last_tick;
        reset_phases_t phases;
        publish_owner(21, 0);
        target_lane = 0;
        competitor = int'(pins.settled.write_cursor);
        want_partial = scenario != "reset_completed";
        want_completed = scenario != "reset_partial";
        last_tick = scenario == "reset_partial" ? 1 : scenario == "reset_completed" ? 8 : 9;
        for (int tick = 0; tick <= last_tick; tick++) begin
            offered = '0;
            if (tick < last_tick)
                offered[target_lane] = word(192, tick, 7);
            if (scenario == "reset_both" && tick < 8)
                offered[competitor] = word(60, tick, 55);
            step();
        end
        for (int p = 0; p < lanes; p++)
            sampled_partial[p] = partial_bytes[p] > 0;
        if (pins.settled.stage_depth[target_lane] != 3'(int'(want_partial) + int'(want_completed)) ||
            sampled_partial[target_lane] != want_partial)
            $fatal(1, "Reset witness did not enter the specified old storage state");
        phases = reset_phases(pins.settled, sampled_partial, 0, lanes);
        $display("TM18_AUDIT_RESET_EDGE profile=%0d scenario=%s depth=%0d partial=%0b stage_bin=%0b edge=%0d",
                 profile, scenario, pins.settled.stage_depth[target_lane],
                 sampled_partial[target_lane], phases[RESET_STAGE], pins.pre_edge + 1);
        if (phases[RESET_PARTIAL] != want_partial || phases[RESET_STAGE] != want_completed ||
            phases[RESET_STAGE_STATUS] != want_completed)
            $fatal(1, "Completed-stage reset credit does not match checked storage");
        start_epoch();
        publish_owner(93, 1);
        drain();
    endtask

    task automatic audit_reset_drain(bit still_draining);
        publish_owner(21, 0);
        offered[0] = word(192, 0, 12);
        offered[0].beat.keep = 8'h05;
        offered[0].beat.last = !still_draining;
        step();
        offered = '0;
        step();
        if (!pins.abort_mark[0].present || !pins.settled.cleanup_pending[0] ||
            pins.settled.draining[0] != still_draining)
            $fatal(1, "Missing reset/drain join precondition");
        $display("TM18_AUDIT_RESET_DRAIN profile=%0d pending=%0b draining=%0b credited=%0b edge=%0d",
                 profile, pins.settled.cleanup_pending[0], pins.settled.draining[0],
                 reset_interrupted_drain(1, pins.settled.draining[0]), pins.pre_edge + 1);
        if (reset_interrupted_drain(1, pins.settled.draining[0]) != still_draining)
            $fatal(1, "Reset interrupted a cleanup whose drain already terminated");
        start_epoch();
        publish_owner(93, 1);
        drain();
    endtask

    task automatic audit_abort(int prior_written, bit cancel, bit unrelated_write = 0,
                               bit partial_successor = 1);
        int close_capture, abort_capture, partial_before;
        bit observed_trigger;
        string trigger_alarm, expected_alarm;
        publish_owner(33, 0);
        producer.cancel_prefix = cancel;
        close_capture = 7 + 8 * prior_written;
        abort_capture = close_capture + (partial_successor ? 2 : 1);
        for (int tick = 0; tick <= abort_capture + 1; tick++) begin
            offered = '0;
            if (tick <= abort_capture)
                offered[0] = word(prior_written == 2 ? 256 : 192, tick, 78);
            if (partial_successor && fault != "absent_trigger" && tick inside {[close_capture-7:close_capture]}) begin
                offered[1] = word(60, tick - (close_capture - 7), 64);
                if (unrelated_write)
                    offered[2] = word(60, tick - (close_capture - 7), 66);
            end
            if (tick == abort_capture)
                offered[0].beat.last = 1;
            partial_before = partial_bytes[0];
            step();
        end
        observed_trigger = partial_before == (partial_successor ? 8 : 0) &&
            pins.old.stage_depth[0] == (partial_successor ? 3'd2 : 3'd1) &&
            pins.abort_mark[0].present && pins.write_grant.present;
        if (unrelated_write)
            observed_trigger &= pins.write_accept && pins.write_grant.ingress_port == 2 &&
                int'(pins.abort_mark[0].assigned_cells) == prior_written;
        else
            observed_trigger &= pins.write_grant.descriptor == pins.abort_mark[0].descriptor &&
                pins.write_grant.canceled == cancel &&
                int'(pins.abort_mark[0].assigned_cells) == prior_written + int'(!cancel);
        trigger_alarm = observed_trigger ? "" : "MISSING_TRIGGER";
        expected_alarm = fault == "absent_trigger" ? "MISSING_TRIGGER" : "";
        if (trigger_alarm != expected_alarm)
            $fatal(1, "Abort qualifier reported %s, expected %s", trigger_alarm, expected_alarm);
        if (trigger_alarm != "") begin
            if (!pins.abort_mark[0].present || pins.pre_edge != 26)
                $fatal(1, "Missing-trigger check did not reach its intended unqualified abort");
            caught_fault = 1;
            $display("TM18_LIFECYCLE_DETECTOR fault=absent_trigger alarm=%s edge=%0d", trigger_alarm, pins.pre_edge);
        end
        $display("TM18_AUDIT_ABORT profile=%0d old_written=%0d canceled=%0b edge=%0d",
                 profile, prior_written, cancel, pins.pre_edge);
        drain();
    endtask

    task automatic audit_reset_publication_return(publication_reset_plan plan);
        bit [PORTS-1:0] retire;
        publish_owner(int'(plan.salt), 0, plan.ingress_lane, plan.kept_egress, plan.tag);
        repeat (plan.gap)
            step();
        publish_owner(int'(plan.salt ^ 8'h5d), 0, plan.tail_lane, plan.return_egress, plan.tag ^ 16'd1, 0);
        // The first cell address/descriptor must be preserved while
        // measuring the independent publication's preceding return.
        for (int b = 0; b < 8; b++) begin
            offered[plan.tail_lane] = word(60, b, int'(plan.salt ^ 8'h83));
            step();
        end
        offered = '0;
        step();
        retire = '0;
        retire[plan.return_egress] = 1;
        step(1, 0, 1, retire);
        if (!pins.settled.publication_pending || !pins.pool_return[plan.return_egress].done ||
            int'(pins.pool_return[plan.return_egress].cell_id) == old_address)
            $fatal(1, "Reset overlap did not observe pending publication and independent retirement");
        start_epoch();
        publish_owner(int'(plan.salt ^ 8'hf5), 1, plan.ingress_lane, plan.kept_egress, plan.tag);
        drain();
    endtask

    task automatic reset_publication_campaign(bit randomized);
        publication_reset_plan plan;
        plan = new;
        plan.ports = lanes;
        if (randomized) begin
            for (int i = 0; i < 12; i++) begin
                if (plan.randomize() != 1)
                    $fatal(1, "Could not solve distinct live reset owners");
                audit_reset_publication_return(plan);
                start_epoch();
            end
        end else begin
            plan.return_egress = 1;
            plan.tail_lane = 1;
            plan.tag = 16'h3165;
            plan.salt = 21;
            audit_reset_publication_return(plan);
        end
    endtask

    task automatic audit_deferred_completion(int assigned);
        int prefix_beats;
        prefix_beats = 8*assigned;
        for (int b = 0; b < prefix_beats; b++) begin
            offered[0] = word(192, b, 87);
            step();
        end
        offered = '0;
        repeat (2)
            step();
        offered[0] = word(192, prefix_beats, 87);
        offered[0].beat.keep = '0;
        offered[0].beat.last = 1;
        step();
        offered = '0;
        step();
        if (!pins.abort_mark[0].present || int'(pins.abort_mark[0].assigned_cells) != assigned)
            $fatal(1, "Deferred cleanup witness missed its checked assigned prefix");
        producer.defer_cleanup_edge = pins.pre_edge + longint'(assigned);
        repeat (assigned-1) begin
            step();
            if (!pins.cleanup_lookup.present || !pins.cleanup.has_cell || pins.cleanup.done)
                $fatal(1, "Deferred cleanup witness missed an intermediate reclaim");
        end
        step();
        if (!pins.cleanup.has_cell || pins.cleanup.done || pins.cleanup_lookup.present)
            $fatal(1, "Deferred cleanup witness missed its final physical return");
        step();
        if (pins.cleanup.has_cell || !pins.cleanup.done || pins.cleanup.released != 3)
            $fatal(1, "Deferred cleanup witness missed the independent terminal credit release");
        $display("TM18_AUDIT_DEFERRED assigned=%0d completed_edge=%0d", assigned, pins.pre_edge);
        drain();
    endtask

    task automatic audit_drain_order(int phase, int assigned, int ordering, bit keep_error = 1,
                                     bit cancel_boundary = 0);
        int malformed_beat, length, close_gap, cleanup_edges;
        bit aborted_with_tail;
        aborted_with_tail = ordering == 0;
        close_gap = 2;
        cleanup_edges = assigned > 0 ? assigned : 1;
        case (phase)
            FIRST: begin malformed_beat = 0; length = 60; end
            INTERIOR: begin malformed_beat = 8*assigned+1; length = 64*assigned+60; end
            BOUNDARY: begin
                malformed_beat = assigned == 0 || cancel_boundary ? 8*(assigned+1) : 8*assigned;
                length = 8*malformed_beat+60;
                close_gap = assigned == 0 || cancel_boundary ? 0 : 2;
            end
            FINAL_FULL: begin malformed_beat = 8*assigned+7; length = 64*assigned+64; end
            FINAL_PARTIAL: begin malformed_beat = 8*assigned+7; length = 64*assigned+60; end
            default: $fatal(1, "Unknown abort framing phase");
        endcase
        producer.cancel_prefix = phase == BOUNDARY && (assigned == 0 || cancel_boundary);
        for (int b = 0; b < malformed_beat; b++) begin
            offered = '0;
            offered[0] = word(length, b, 169);
            if (assigned == 2 && b inside {[3:10]})
                offered[1] = word(60, b-3, 57);
            step();
        end
        offered = '0;
        repeat (close_gap)
            step();
        offered[0] = word(length, malformed_beat, 169);
        if (keep_error)
            offered[0].beat.keep = 0;
        offered[0].beat.last = aborted_with_tail;
        step();
        offered = '0;
        if (ordering == 1 && cleanup_edges == 1) begin
            offered[0] = word(60, 0, 142);
            offered[0].beat.last = 1;
        end
        step();
        if (!pins.abort_mark[0].present || int'(pins.abort_mark[0].assigned_cells) != assigned ||
            pins.settled.draining[0] == aborted_with_tail)
            $fatal(1, "Malformed frame did not reach phase %0d assigned %0d order %0d", phase, assigned, ordering);
        offered = '0;
        if (ordering == 3) begin
            start_epoch();
        end else begin
            for (int cleanup_edge = 1; cleanup_edge <= cleanup_edges; cleanup_edge++) begin
                if (ordering == 1 && cleanup_edge+1 == cleanup_edges) begin
                    offered[0] = word(60, 0, 142);
                    offered[0].beat.last = 1;
                end
                step();
                offered = '0;
                if (pins.cleanup.done != (cleanup_edge == cleanup_edges) ||
                    pins.settled.draining[0] != (ordering == 2 || (ordering == 1 && cleanup_edge < cleanup_edges)))
                    $fatal(1, "Malformed frame missed physical cleanup/drain ordering");
                if (assigned == 2 && cleanup_edge == 1 &&
                    (!pins.cleanup_lookup.present || pins.cleanup_lookup.address == pins.cleanup_lookup.successor ||
                     pins.cleanup_lookup.address + 1 == pins.cleanup_lookup.successor ||
                     pins.cleanup_lookup.successor + 1 == pins.cleanup_lookup.address))
                    $fatal(1, "Reclaim witness did not traverse genuinely fragmented cells");
            end
            if (ordering == 2) begin
                offered[0] = word(60, 0, 142);
                offered[0].beat.last = 1;
                step();
                offered = '0;
                step();
                if (!pins.old.draining[0] || pins.settled.draining[0])
                    $fatal(1, "Trailing TLAST did not terminate drain after cleanup");
            end
            drain();
            start_epoch();
        end
        producer.cancel_prefix = 0;
    endtask

    task automatic audit_abort_grid();
        int epochs;
        for (int phase = FIRST; phase <= FINAL_PARTIAL; phase++) begin
            for (int assigned = 0; assigned < (phase == FIRST ? 1 : 3); assigned++) begin
                for (int ordering = 0; ordering < 4; ordering++) begin
                    audit_drain_order(phase, assigned, ordering);
                    epochs++;
                end
            end
            if (phase inside {FIRST, INTERIOR, BOUNDARY})
                audit_drain_order(phase, 0, 0, 0);
            else
                audit_drain_order(phase, 0, 2, 0);
            epochs++;
        end
        offered[0] = word(producer.max_frame, 0, 91);
        offered[0].beat.keep = '0;
        offered[0].beat.last = 1;
        step();
        offered = '0;
        step();
        if (!pins.abort_mark[0].present)
            $fatal(1, "Maximum length abort did not trigger");
        $display("TM18_AUDIT_ABORT_GRID checked=%0d", epochs+1);
        drain();
    endtask

    initial begin
        string scenario, trace, replay;
        premature_credit_model wrong_delta;
        if (!$value$plusargs("profile=%d", profile) || !(profile inside {PRIMARY, SMALL}) ||
            !$value$plusargs("audit=%s", scenario) || !$value$plusargs("record=%s", trace))
            $fatal(1, "Select the lifecycle audit case and trace");
        trace_fd = $fopen(trace, "w");
        if (trace_fd == 0)
            $fatal(1, "Cannot record the audit trace");
        if ($value$plusargs("replay=%s", replay)) begin
            replay_fd = $fopen(replay, "r");
            if (replay_fd == 0)
                $fatal(1, "Cannot open lifecycle replay");
        end
        lanes = profile == SMALL ? 2 : 4;
        producer = new(profile);
        void'($value$plusargs("fault=%s", fault));
        if (fault == "wrong_reclaim_delta") begin
            wrong_delta = new(profile);
            monitor = wrong_delta;
        end else
            monitor = new(profile);
        for (int q = 0; q < lanes * CLASS_COUNT; q++) begin
            policy.limit[q] = 11'(producer.cells);
            policy.threshold[q] = 1;
        end
        start_epoch();
        case (scenario)
            "reset_partial", "reset_completed", "reset_both": audit_storage(scenario);
            "reset_draining": audit_reset_drain(1);
            "reset_after_tail": audit_reset_drain(0);
            "reset_publication_return": reset_publication_campaign(0);
            "reset_publication_random": reset_publication_campaign(1);
            "abort_first_commit": audit_abort(0, 0);
            "abort_first_cancel": audit_abort(0, 1);
            "abort_second_commit": audit_abort(1, 0);
            "abort_second_cancel": audit_abort(1, 1);
            "defer_one_cell": audit_deferred_completion(1);
            "defer_two_cells": audit_deferred_completion(2);
            "abort_lifetimes": audit_abort_grid();
            "abort_boundary_cancel": begin
                audit_drain_order(BOUNDARY, 1, 0, 1, 1);
                drain();
            end
            "abort_third_commit": audit_abort(2, 0);
            "abort_third_cancel": audit_abort(2, 1);
            "abort_unrelated_first": audit_abort(0, 0, 1);
            "abort_unrelated_second": audit_abort(1, 0, 1);
            "abort_unrelated_third": audit_abort(2, 0, 1);
            "abort_third_boundary_commit": audit_abort(2, 0, 0, 0);
            "abort_third_boundary_cancel": audit_abort(2, 1, 0, 0);
            default: $fatal(1, "Unknown lifecycle audit case %s", scenario);
        endcase
        if (fault != "" && !caught_fault)
            $fatal(1, "Missing activation for lifecycle fault %s", fault);
        if (replay_fd != 0) begin
            edge_t remaining;
            if ($fscanf(replay_fd, "%h", remaining) == 1)
                $fatal(1, "Lifecycle replay contained additional samples");
            $fclose(replay_fd);
            $display("TM18_LIFECYCLE_REPLAY_EXACT %0d observations", record_count);
        end
        $fclose(trace_fd);
        $display("TM18_LIFECYCLE_AUDIT_PASS profile=%0d scenario=%s", profile, scenario);
        $finish;
    end
endmodule
