class ingress_reset_plan extends ingress_ecn_plan;
    randc bit [2:0] phase;
    rand bit long_abort;
    rand bit defer_reset;
    rand int unsigned return_offset, owner_gap;

    constraint reachable_phase {
        phase < 6;
        return_offset inside {[1:ports-1]};
        owner_gap inside {[0:7]};
    }

    function new(string name = "ingress_reset_plan");
        super.new(name);
    endfunction
endclass

class ingress_reset_sequence extends ingress_targeted_workload;
    function new(string name = "ingress_reset_sequence");
        super.new(name);
    endfunction

    task prepare_abort(ingress_reset_plan plan, bit finish_drain, bit hold_next);
        int p, prefix_beats;
        p = int'(plan.publisher);
        prefix_beats = hold_next || plan.long_abort ? 16 : 8;
        for (int b = 0; b < prefix_beats; b++) begin
            offers[p] = wire_word(192, b, plan, 3, 0);
            sample_edge();
        end
        // A gap lets the acknowledged prefix become physical ownership.
        offers = '0;
        sample_edge();
        sample_edge();
        offers[p] = wire_word(192, prefix_beats, plan, 3, 0);
        offers[p].beat.keep = 8'h05;
        offers[p].beat.last = finish_drain;
        sample_edge();
        offers = '0;
        if (finish_drain)
            offers[p] = wire_word(60, 0, plan, 4, 0);
        sample_edge();
        if (!observed.pins.abort_mark[p].present || !observed.settled.cleanup_pending[p] ||
            observed.settled.draining[p] == finish_drain ||
            int'(observed.pins.abort_mark[p].assigned_cells) != prefix_beats / 8)
            $fatal(1, "Reset target failed its checked abort prefix");
        if (hold_next) begin
            offers[p] = wire_word(60, 1, plan, 4, 0);
            sample_edge();
            offers[p] = wire_word(60, 2, plan, 4, 0);
            drive(1, 1, 0, '0);
            if (accepted[p] || observed.pins.ready[p] || observed.pins.pop[p] ||
                observed.settled.capture_depth[p] != 2)
                $fatal(1, "Reset target missed the full capture hold before reset");
        end else if (!finish_drain && plan.defer_reset) begin
            // The frame still has no TLAST after any physical reclaim.
            sample_edge();
        end
        offers = '0;
    endtask

    task epoch(ingress_reset_plan plan);
        int p, qid;
        publication_t old_owner, new_owner;
        logic [511:0] before_word, after_word;
        bit [PORTS-1:0] retire;
        p = int'(plan.publisher);
        qid = CLASS_COUNT * int'(plan.egress) + int'(plan.traffic_class);
        begin_targets();
        current_policy = defaults();
        sample_edge();
        send_tail(p, 0, 60, plan, 1, 0);
        sample_edge();
        sample_edge();
        if (!observed.pins.ram_write.present)
            $fatal(1, "Reuse prefix did not write useful bytes to physical RAM");
        before_word = observed.pins.ram_write.data;
        wait_old_owner(qid, plan.tag_seed ^ 16'd1, 0);
        old_owner = observed.pins.publication;
        case (plan.phase)
            0: begin
                offers[p] = wire_word(60, 0, plan, 2, 0);
                offers[plan.abort_source] = wire_word(65, 0, plan, 6, 0);
                sample_edge();
                if (observed.settled.capture_depth[p] != 1 ||
                    observed.settled.capture_depth[plan.abort_source] != 1)
                    $fatal(1, "Reset target missed simultaneous captured headers");
            end
            1: prepare_abort(plan, 1, 1);
            2: prepare_abort(plan, 1, 0);
            3: prepare_abort(plan, 0, 0);
            4: begin
                int return_egress, return_qid;
                return_egress = (int'(plan.egress) + int'(plan.return_offset)) % ports;
                return_qid = CLASS_COUNT * return_egress + int'(plan.traffic_class);
                // Keep the first physical identity live while a different
                // owner retires at the final write of a third packet.
                repeat (plan.owner_gap)
                    sample_edge();
                send_tail(int'(plan.abort_source), 0, 60, plan, 7, 0, return_qid);
                wait_old_owner(return_qid, plan.tag_seed ^ 16'd7);
                send_tail(p, 0, 60, plan, 2, 0);
                sample_edge();
                retire = '0;
                retire[return_egress] = 1;
                sample_edge(retire);
                if (!observed.settled.publication_pending || !observed.pins.pool_return[return_egress].done ||
                    observed.pins.pool_return[return_egress].cell_id == old_owner.first_cell ||
                    observed.settled.pool.held[qid] != 2)
                    $fatal(1, "Reset target missed publication and retirement with a distinct retained owner");
            end
            5: begin
                for (int b = 0; b < 8; b++) begin
                    offers[p] = wire_word(192, b, plan, 2, 0);
                    sample_edge();
                end
                offers = '0;
                sample_edge();
                if (!observed.pins.assembly_close[p] || observed.settled.stage_depth[p] != 1)
                    $fatal(1, "Reset target missed a registered complete unwritten word");
            end
            default: $fatal(1, "Unknown state-targeted reset phase");
        endcase
        begin_targets();
        sample_edge();
        plan.payload_seed ^= 32'hff7eb812;
        send_tail(p, 0, 60, plan, 1, 0);
        sample_edge();
        sample_edge();
        if (!observed.pins.ram_write.present)
            $fatal(1, "Reuse successor did not write after reset");
        after_word = observed.pins.ram_write.data;
        wait_old_owner(qid, plan.tag_seed ^ 16'd1, 0);
        new_owner = observed.pins.publication;
        if (new_owner.descriptor != old_owner.descriptor || new_owner.first_cell != old_owner.first_cell ||
            new_owner.tag_value != old_owner.tag_value || before_word[479:0] == after_word[479:0])
            $fatal(1, "Reset phase %0d missed reuse. Descriptor %0d/%0d address %0d/%0d tag %0d/%0d changed=%0b",
                   plan.phase, old_owner.descriptor, new_owner.descriptor, old_owner.first_cell, new_owner.first_cell,
                   old_owner.tag_value, new_owner.tag_value, before_word[479:0] != after_word[479:0]);
        stop_when_drained(48);
    endtask

    task body();
        ingress_reset_plan plan;
        bit random_run;
        int epochs;
        plan = new;
        plan.ports = ports;
        random_run = workload_name == "targeted_reset_random";
        epochs = random_run ? 24 : 6;
        active_budget = 128;
        for (int i = 0; i < epochs; i++) begin
            if (random_run) begin
                if (plan.randomize() != 1)
                    $fatal(1, "Could not solve asynchronous reset scenario");
            end else begin
                plan.phase = 3'(i);
                plan.publisher = 0;
                plan.abort_source = 1;
                plan.egress = 0;
                plan.traffic_class = 0;
                plan.tag_seed = 16'ha28d;
                plan.payload_seed = 32'ha9d1861d;
                plan.long_abort = 1;
                plan.defer_reset = 0;
                plan.return_offset = 1;
                plan.owner_gap = 0;
            end
            epoch(plan);
        end
        if (active_seen < active_budget)
            $fatal(1, "Reset campaign did not reach its active-edge budget");
        $display("TM18_TARGETED_RESET epochs=%0d independent_random=%0b active=%0d", epochs, random_run, active_seen);
    endtask
endclass
