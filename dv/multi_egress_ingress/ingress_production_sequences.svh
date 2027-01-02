    class ingress_production_workload extends ingress_workload;
        function new(string name = "production_traffic");
            super.new(name);
        endfunction

        task body();
            int next_reset;
            bit pending_source;
            restart();
            if (workload_name == "reset_reuse")
                next_reset = 128 + $urandom_range(383);
            for (int edge_number = 0; edge_number < active_budget; edge_number++) begin
                if (workload_name == "reset_reuse" && edge_number == next_reset) begin
                    restart();
                    next_reset += 128 + $urandom_range(1919);
                end
                cycle(edge_number, 1);
            end
            for (int drain_edge = 0; drain_edge < 65536; drain_edge++) begin
                cycle(drain_edge, 0);
                pending_source = 0;
                for (int p = 0; p < ports; p++)
                    pending_source |= sending[p] != null || offers[p].valid;
                if (idle_seen && !pending_source) begin
                    drive(1, 0, 0, '1);
                    return;
                end
            end
            `uvm_fatal("PRODUCTION_DRAIN", "Continuous ingress traffic did not drain")
        endtask
    endclass

    class ingress_status_metadata_reuse extends ingress_targeted_workload;
        function new(string name = "ingress_status_metadata_reuse");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan good = new;
            good.tag_seed = 16'h4bef;
            good.payload_seed = 32'hc0d364a5;
            begin_targets();
            sample_edge('1);

            // Write both polarities in every physical status slot. Rejected
            // headers must retain their raw fields in the ordered disposition.
            for (int pass = 0; pass < 3; pass++) begin
                for (int slot = 0; slot < RX_DISPOSITION_DEPTH; slot++) begin
                    for (int lane = 0; lane < ports; lane++) begin
                        offers[lane].valid = 1;
                        offers[lane].beat = '{64'd0, 8'hff, 1'b1};
                        offers[lane].metadata = pass == 1 ? '1 : '0;
                    end
                    sample_edge('1);
                end
            end
            for (int beat = 0; beat < 8; beat++) begin
                for (int lane = 0; lane < ports; lane++)
                    offers[lane] = wire_word(60, beat, good, lane, 0, lane * CLASS_COUNT);
                sample_edge('1);
            end
            offers = '0;
            stop_when_drained(96);
        endtask
    endclass

    class ingress_status_depth_pressure extends ingress_targeted_workload;
        function new(string name = "ingress_status_depth_pressure");
            super.new(name);
        endfunction

        task pressure_epoch(int watched_lane, bit rotate_write_cursor);
            ingress_ecn_plan good = new;
            int required_depth, required_hold_depth, peak_depth, highest_insert, highest_pop;
            int first_length, sent;
            bit saw_blocked_head, full_hold, full_exchange, saw_double_completion;
            bit [RX_DISPOSITION_DEPTH:0] insert_at, pop_at;
            bit double_case = workload_name == "status_double_completion";
            bit full_case = workload_name inside {"status_full_pressure", "native_status_lanes"} || double_case;
            required_depth = full_case ? (ports == 4 ? RX_DISPOSITION_DEPTH : 5) : (ports == 4 ? 4 : 3);
            required_hold_depth = full_case && ports == 2 ? 4 : required_depth;
            first_length = full_case ? 65 : 64;
            good.tag_seed = 16'h7db5;
            good.payload_seed = 32'h64a6cc19;
            begin_targets();
            sample_edge('0);
            if (rotate_write_cursor) begin
                // A completed frame makes this lane last in the next rotation.
                send_tail(watched_lane, 0, 60, good, 64, 0, watched_lane * CLASS_COUNT);
                wait_old_owner(watched_lane * CLASS_COUNT, good.tag_seed ^ 16'd64, 0);
                stop_when_drained(96);
                sample_edge('0);
            end

            // In the full-ring case the last ingress must wait for two rounds
            // of mandatory cell writes. During that wait it admits the rejects.
            for (int beat = 0; beat < (first_length + 7) / 8; beat++) begin
                for (int lane = 0; lane < ports; lane++)
                    offers[lane] = wire_word(first_length, beat, good, lane, 0, lane * CLASS_COUNT);
                sample_edge('0);
            end
            for (int attempt = 0; attempt < 3 * RX_DISPOSITION_DEPTH; attempt++) begin
                edge_t observation;
                int old_depth;
                offers = '0;
                if (sent < RX_DISPOSITION_DEPTH) begin
                    offers[watched_lane] = wire_word(64, 0, good, ports + sent, 0);
                    // The seventh younger insertion fills the ring. Its early
                    // terminator marks an empty abort one edge before publication.
                    if (!(double_case && sent == RX_DISPOSITION_DEPTH - 2))
                        offers[watched_lane].metadata.destination = 8'hff;
                    offers[watched_lane].beat.last = 1;
                end
                drive(1, 1, 0, '0);
                if (offers[watched_lane].valid && accepted[watched_lane])
                    sent++;
                observation = observed.pins;
                old_depth = int'(observation.old.status_depth[watched_lane]);
                if (old_depth > peak_depth)
                    peak_depth = old_depth;
                if (observation.status_insert[watched_lane] && old_depth > highest_insert)
                    highest_insert = old_depth;
                if (observation.status_pop[watched_lane] && old_depth > highest_pop)
                    highest_pop = old_depth;
                saw_blocked_head |= old_depth >= required_hold_depth && !observation.status_pop[watched_lane];
                if (old_depth <= RX_DISPOSITION_DEPTH) begin
                    insert_at[old_depth] |= observation.status_insert[watched_lane];
                    pop_at[old_depth] |= observation.status_pop[watched_lane];
                end
                if (old_depth == RX_DISPOSITION_DEPTH) begin
                    saw_double_completion |= $countones(observation.status_ready_write[watched_lane]) == 2 &&
                        !observation.status_insert[watched_lane] && !observation.status_pop[watched_lane];
                    full_hold |= !observation.status_insert[watched_lane] && !observation.status_pop[watched_lane] &&
                        observation.old.capture_depth[watched_lane] != 0 && !observation.pop[watched_lane] &&
                        !observation.old.assembling[watched_lane] && !observation.old.draining[watched_lane] &&
                        !observation.old.cleanup_pending[watched_lane];
                    full_exchange |= observation.status_insert[watched_lane] && observation.status_pop[watched_lane];
                end
            end
            if (sent != RX_DISPOSITION_DEPTH)
                `uvm_fatal("STATUS_DEPTH_PRESSURE", "The source did not send every planned reject")
            offers = '0;
            stop_when_drained(160);
            if (highest_insert < required_depth || highest_pop < required_depth || !saw_blocked_head)
                `uvm_fatal("STATUS_DEPTH_PRESSURE", $sformatf("Required insert/pop depth %0d and hold depth %0d, peak %0d, insert %0d, pop %0d, hold %0b",
                            required_depth, required_hold_depth, peak_depth, highest_insert, highest_pop, saw_blocked_head))
            if (full_case && !double_case && ports == 4 && !(full_hold && full_exchange && insert_at[7] && pop_at[7] &&
                                            insert_at[8] && pop_at[8]))
                `uvm_fatal("STATUS_FULL_PRESSURE", "The full-ring hold or exchange and the depth-7 neighbors were missed")
            if (double_case && !saw_double_completion)
                `uvm_fatal("STATUS_DOUBLE_COMPLETION", "An older publication and younger cleanup must complete on the full-ring hold edge")
            `uvm_info("STATUS_DEPTH_PRESSURE",
                      $sformatf("lane=%0d peak=%0d insert=%0d pop=%0d hold=%0b full_hold=%0b full_exchange=%0b insert_mask=%h pop_mask=%h",
                                watched_lane, peak_depth, highest_insert, highest_pop, saw_blocked_head,
                                full_hold, full_exchange, insert_at, pop_at), UVM_LOW)
        endtask

        task body();
            if (workload_name == "native_status_lanes") begin
                for (int lane = 0; lane < ports; lane++)
                    pressure_epoch(lane, 1);
            end else
                pressure_epoch(ports-1, 0);
        endtask
    endclass

    class ingress_format_lifetime extends ingress_targeted_workload;
        int expected_aborts;

        function new(string name = "ingress_format_lifetime");
            super.new(name);
        endfunction

        task send_fault(ingress_ecn_plan plan, int length, int fault_beat, bit [2:0] fault, int pause);
            int final_beat = (length - 1) / 8;
            int lane = expected_aborts % ports;
            bit needs_terminator;
            for (int beat = 0; beat <= fault_beat; beat++) begin
                offers[lane] = wire_word(length, beat, plan, expected_aborts, 0, lane * CLASS_COUNT);
                if (beat == fault_beat) begin
                    if (fault[0])
                        offers[lane].beat.keep ^= 8'h02;
                    if (fault[1])
                        offers[lane].beat.last = 1;
                    if (fault[2])
                        offers[lane].beat.last = 0;
                    needs_terminator = !offers[lane].beat.last;
                end
                sample_edge('0);
            end
            offers = '0;
            if (needs_terminator) begin
                repeat (pause)
                    sample_edge('0);
                offers[lane] = wire_word(length, final_beat, plan, expected_aborts, 0, lane * CLASS_COUNT);
                sample_edge('0);
                offers = '0;
            end
            // Each epoch releases all ownership with the physical sinks stalled.
            for (int wait_edge = 0; wait_edge < 4 * ((length + 63) / 64) + 16; wait_edge++) begin
                sample_edge('0);
                if (idle_seen) begin
                    expected_aborts++;
                    return;
                end
            end
            `uvm_fatal("FORMAT_LIFETIME", "Malformed frame did not release and drain with stalled sinks")
        endtask

        task body();
            ingress_ecn_plan plan = new;
            int nonfinal_beats[6] = '{0, 1, 8, 9, 16, 17};
            int pauses[3] = '{0, 1, 12};
            plan.tag_seed = 16'h8b7a;
            plan.payload_seed = 32'h5783ce04;
            begin_targets();
            sample_edge('0);
            foreach (pauses[index]) begin
                foreach (nonfinal_beats[phase])
                    for (int fault = 1; fault <= 3; fault++)
                        send_fault(plan, max_frame, nonfinal_beats[phase], 3'(fault), pauses[index]);
                for (int partial = 0; partial < 2; partial++) begin
                    int length = max_frame - partial;
                    send_fault(plan, length, (length - 1) / 8, 3'b001, pauses[index]);
                    send_fault(plan, length, (length - 1) / 8, 3'b100, pauses[index]);
                    send_fault(plan, length, (length - 1) / 8, 3'b101, pauses[index]);
                end
            end
            for (int beat = 0; beat < 8; beat++) begin
                offers[0] = wire_word(60, beat, plan, expected_aborts, 0, 0);
                sample_edge('1);
            end
            offers = '0;
            stop_when_drained(160);
        endtask
    endclass

    class ingress_format_reset extends ingress_targeted_workload;
        function new(string name = "ingress_format_reset");
            super.new(name);
        endfunction

        task mark_without_last(ingress_ecn_plan plan, int length, int bad_beat);
            begin_targets();
            sample_edge();
            for (int beat = 0; beat <= bad_beat; beat++) begin
                offers[0] = wire_word(length, beat, plan, 1, 0, 0);
                if (beat == bad_beat) begin
                    offers[0].beat.last = 0;
                    offers[0].beat.keep ^= 8'h01;
                end
                sample_edge();
                if (beat + 1 == bad_beat && bad_beat % 8 == 0) begin
                    offers = '0;
                    sample_edge();
                end
            end
            offers = '0;
            sample_edge();
            if (!observed.pins.abort_mark[0].present || !observed.settled.draining[0] ||
                int'(observed.pins.abort_mark[0].assigned_cells) != bad_beat / 8)
                `uvm_fatal("FORMAT_RESET", "The source missed the marked, unterminated drain")
            `uvm_info("FORMAT_RESET", $sformatf("length=%0d fault_beat=%0d assigned=%0d edge=%0d",
                      length, bad_beat, observed.pins.abort_mark[0].assigned_cells,
                      observed.pins.pre_edge), UVM_LOW)
        endtask

        task body();
            ingress_ecn_plan plan = new;
            int lengths[12] = '{192, 192, 192, 192, 192, 192, 64, 128, 192, 60, 65, 129};
            int fault_beats[12] = '{0, 1, 8, 9, 16, 17, 7, 15, 23, 7, 8, 16};
            bit completed;
            plan.tag_seed = 16'h4eac;
            plan.payload_seed = 32'hd37c9201;
            // Reset the preceding marked drain without offering a terminator.
            foreach (lengths[i])
                mark_without_last(plan, lengths[i], fault_beats[i]);

            // The last reset leads into a separate one-cell final-partial
            // case. Delay its terminator until cleanup has completed.
            mark_without_last(plan, 65, 8);
            repeat (10) begin
                sample_edge();
                completed |= observed.pins.cleanup.done;
            end
            if (!completed || !observed.settled.draining[0] || observed.settled.cleanup_pending[0])
                `uvm_fatal("FORMAT_RESET", "Cleanup did not finish before the delayed terminator")
            offers[0] = wire_word(65, 8, plan, 1, 0, 0);
            sample_edge();
            offers = '0;
            sample_edge();
            send_tail(0, 0, 60, plan, 2, 0, 0);
            stop_when_drained(96);
        endtask
    endclass

    class ingress_format_turnover extends ingress_targeted_workload;
        function new(string name = "ingress_format_turnover");
            super.new(name);
        endfunction

        task close_drain(ingress_ecn_plan plan, int length, bit delayed);
            bit completed_early;
            int last_beat = (length - 1) / 8;
            begin_targets();
            sample_edge();
            for (int beat = 0; beat <= last_beat; beat++) begin
                offers[0] = wire_word(length, beat, plan, 1, 0, 0);
                if (beat == last_beat)
                    offers[0].beat.last = 0;
                sample_edge();
            end
            offers = '0;
            sample_edge();
            if (!observed.pins.abort_mark[0].present || observed.pins.abort_mark[0].assigned_cells != 2)
                `uvm_fatal("FORMAT_TURNOVER", "The final-beat fault did not mark a two-cell prefix")
            if (delayed) begin
                repeat (3) begin
                    sample_edge();
                    completed_early |= observed.pins.cleanup.done;
                end
                if (!completed_early || !observed.settled.draining[0])
                    `uvm_fatal("FORMAT_TURNOVER", "The delayed terminator missed completed cleanup")
            end
            offers[0] = wire_word(length, last_beat, plan, 1, 0, 0);
            sample_edge();
            offers = '0;
            sample_edge();
            if (!observed.pins.old.draining[0] || !observed.pins.discard[0] || observed.settled.draining[0] ||
                observed.pins.cleanup.done != !delayed)
                `uvm_fatal("FORMAT_TURNOVER", "Drain termination did not match the chosen cleanup edge")
            `uvm_info("FORMAT_TURNOVER", $sformatf("length=%0d assigned=2 delayed=%0b", length, delayed), UVM_LOW)
            stop_when_drained(96);
        endtask

        task mark_with_staging(ingress_ecn_plan plan, int old_written, bit partial, bit commit, bit reset_next);
            int watched_lane, fault_beat;
            edge_t sample;
            watched_lane = partial ? (commit ? 1 : 2) : (commit ? 0 : 1);
            fault_beat = (old_written + 1) * 8 + int'(partial);
            begin_targets();
            sample_edge();
            for (int beat = 0; beat <= fault_beat; beat++) begin
                for (int lane = 0; lane <= watched_lane; lane++) begin
                    offers[lane] = wire_word(max_frame, beat, plan, lane, 0, lane * CLASS_COUNT);
                    if (beat == fault_beat) begin
                        offers[lane].beat.last = !reset_next;
                        offers[lane].beat.keep ^= 8'h01;
                    end
                end
                sample_edge();
            end
            offers = '0;
            sample_edge();
            sample = observed.pins;
            if (!sample.abort_mark[watched_lane].present ||
                int'(sample.abort_mark[watched_lane].assigned_cells) != old_written + int'(commit) ||
                (sample.write_accept && int'(sample.write_grant.ingress_port) == watched_lane) != commit ||
                observed.settled.draining[watched_lane] != reset_next)
                `uvm_fatal("FORMAT_TURNOVER", "The mark missed its selected staged-write and drain boundary")
            `uvm_info("FORMAT_TURNOVER", $sformatf("old_written=%0d partial=%0b commit=%0b reset=%0b",
                old_written, partial, commit, reset_next), UVM_LOW)
            if (!reset_next)
                stop_when_drained(96);
        endtask

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'h9f24;
            plan.payload_seed = 32'h951bd06a;
            mark_with_staging(plan, 0, 0, 0, 1);
            for (int last_partial = 0; last_partial < 2; last_partial++)
                for (int delayed = 0; delayed < 2; delayed++)
                    close_drain(plan, 192 - last_partial, 1'(delayed));
            for (int written = 0; written < (ports == 4 ? 3 : 2); written++) begin
                mark_with_staging(plan, written, 1, 1, 0);
                if (ports == 4)
                    mark_with_staging(plan, written, 1, 0, 0);
            end
            if (ports == 4)
                mark_with_staging(plan, 2, 0, 1, 0);
            begin_targets();
            sample_edge();
            send_tail(0, 0, 60, plan, 7, 0, 0);
            stop_when_drained(96);
        endtask
    endclass

    class ingress_older_write_younger_frame extends ingress_targeted_workload;
        function new(string name = "ingress_older_write_younger_frame");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan older = new;
            ingress_ecn_plan younger = new;
            bit abort_younger = workload_name == "older_write_younger_abort";
            older.tag_seed = 16'hb4e7;
            older.payload_seed = 32'h11ca26d2;
            younger.tag_seed = older.tag_seed;
            younger.payload_seed = 32'hd280f453;
            begin_targets();
            sample_edge('1);

            // All old final cells close together. With the reset write cursor,
            // lane p writes p edges after lane zero. Capturing the next header
            // one edge earlier puts its old-head service on that write edge.
            for (int cycle = 0; cycle < 16 + ports; cycle++) begin
                for (int lane = 0; lane < ports; lane++) begin
                    int younger_beat = cycle - 8 - lane;
                    offers[lane] = '0;
                    if (cycle < 8)
                        offers[lane] = wire_word(64, cycle, older, lane, 0, lane * CLASS_COUNT);
                    else if (younger_beat == 0 && abort_younger) begin
                        offers[lane] = wire_word(60, 0, younger, lane, 0, lane * CLASS_COUNT);
                        offers[lane].beat.last = 1;
                        offers[lane].beat.keep = 8'h01;
                    end else if (!abort_younger && younger_beat inside {[0:7]})
                        offers[lane] = wire_word(60, younger_beat, younger, lane, 0, lane * CLASS_COUNT);
                end
                sample_edge('1);
            end
            offers = '0;
            stop_when_drained(160);
        endtask
    endclass

    class ingress_full_capture_abort extends ingress_targeted_workload;
        function new(string name = "ingress_full_capture_abort");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int sent;
            bit held_offer, neighbor;
            neighbor = workload_name == "capture_pressure_neighbor";
            plan.tag_seed = 16'h2fbc;
            plan.payload_seed = 32'hc3d2501e;
            begin_targets();
            sample_edge();
            for (int beat = 0; beat < 16; beat++) begin
                for (int lane = 0; lane < 2; lane++)
                    offers[lane] = wire_word(192, beat, plan, lane, 0, lane * CLASS_COUNT);
                sample_edge();
            end
            offers = '0;
            repeat (2)
                sample_edge();
            for (int lane = 0; lane < 2; lane++) begin
                offers[lane] = wire_word(192, 16, plan, lane, 0, lane * CLASS_COUNT);
                offers[lane].beat.last = 1;
            end
            sample_edge();
            offers = '0;
            if (neighbor)
                repeat (5)
                    sample_edge();
            for (int tick = 0; tick < 16 && sent < 3; tick++) begin
                offers[1] = wire_word(60, 0, plan, 4 + sent, 0, CLASS_COUNT);
                offers[1].metadata.destination = 8'hff;
                offers[1].beat.last = 1;
                drive(1, 1, 0, '0);
                if (accepted[1])
                    sent++;
                else if (int'(observed.pins.old.capture_depth[1]) == RX_CAPTURE_DEPTH &&
                         observed.pins.old.cleanup_pending[1] && !observed.pins.pop[1])
                    held_offer = 1;
            end
            if (sent != 3 || held_offer != !neighbor)
                `uvm_fatal("CAPTURE_PRESSURE", "The source missed the selected full capture hold boundary")
            offers = '0;
            repeat (6)
                sample_edge();
            send_tail(0, 0, 60, plan, 8, 0, 0);
            stop_when_drained(96);
        endtask
    endclass

    class ingress_returned_credit_boundary extends ingress_targeted_workload;
        function new(string name = "ingress_returned_credit_boundary");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int younger_queue;
            plan.tag_seed = 16'h1de7;
            plan.payload_seed = 32'h58c421af;
            younger_queue = int'(workload_name == "returned_credit_neighbor");
            begin_targets();
            current_policy.limit[0] = 1;
            sample_edge();
            offers[0] = wire_word(60, 0, plan, 0, 0, 0);
            offers[0].beat.last = 1;
            sample_edge();
            offers = '0;
            offers[1] = wire_word(60, 0, plan, 1, 0, younger_queue);
            offers[1].beat.last = 1;
            sample_edge();
            if (!observed.pins.abort_mark[0].present || observed.pins.abort_mark[0].assigned_cells != 0)
                `uvm_fatal("RETURNED_CREDIT", "The zero-cell abort did not reserve the last queue credit")
            offers = '0;
            sample_edge();
            if (!observed.pins.cleanup.done || observed.pins.cleanup.qid != 0 ||
                observed.pins.cleanup.released != 1 || observed.pins.old.pool.held[0] != 1 ||
                !observed.pins.decision[0].present || int'(observed.pins.decision[0].qid) != younger_queue ||
                observed.pins.reserve[0].present != (younger_queue != 0) || !observed.pins.discard[1])
                `uvm_fatal("RETURNED_CREDIT", "The request missed the same-edge old-credit boundary")
            repeat (8)
                sample_edge();
            send_tail(0, 0, 60, plan, 2, 0, 0);
            stop_when_drained(96);
        endtask
    endclass

    class ingress_disposition_after_reuse extends ingress_targeted_workload;
        function new(string name = "ingress_disposition_after_reuse");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int younger_lane;
            int unsigned old_descriptor;
            plan.tag_seed = 16'h5c70;
            plan.payload_seed = 32'h87b14a23;
            younger_lane = int'(workload_name == "disposition_reuse_neighbor");
            begin_targets();
            sample_edge();
            offers[0] = wire_word(60, 0, plan, 0, 0, 0);
            offers[0].beat.last = 1;
            sample_edge();
            offers = '0;
            sample_edge();
            if (!observed.pins.abort_mark[0].present || observed.pins.abort_mark[0].assigned_cells != 0)
                `uvm_fatal("DISPOSITION_REUSE", "The opening frame did not mark a zero-cell abort")
            old_descriptor = observed.pins.abort_mark[0].descriptor;
            offers[younger_lane] = wire_word(60, 0, plan, 1, 0, 0);
            sample_edge();
            if (!observed.pins.cleanup.done || observed.pins.cleanup.descriptor != old_descriptor)
                `uvm_fatal("DISPOSITION_REUSE", "The abort did not release the old descriptor")
            offers[younger_lane] = wire_word(60, 1, plan, 1, 0, 0);
            sample_edge();
            if (!observed.pins.status_pop[0] || !observed.pins.pulse[0].valid ||
                observed.pins.pulse[0].tag_value != plan.tag_seed ||
                !observed.pins.installed_owner[younger_lane].present ||
                observed.pins.installed_owner[younger_lane].descriptor != old_descriptor)
                `uvm_fatal("DISPOSITION_REUSE", "The new admission missed the old disposition and descriptor reuse")
            send_tail(younger_lane, 2, 60, plan, 1, 0, 0);
            stop_when_drained(96);
        endtask
    endclass

`ifdef TM20_COMPONENT
`ifndef TM20_REAL_POOLS
    localparam bit ROTATING_CALLER = 1;
`else
    localparam bit ROTATING_CALLER = 0;
`endif
`else
    localparam bit ROTATING_CALLER = 0;
`endif

    class ingress_disposition_order extends ingress_targeted_workload;
        function new(string name = "ingress_disposition_order");
            super.new(name);
        endfunction

        task epoch(bit delay_older_write);
            localparam int WATCHED = 1;
            ingress_ecn_plan plan = new;
            int unsigned abort_descriptor;
            plan.tag_seed = 16'h246d;
            plan.payload_seed = 32'h2bcdf965;
            begin_targets();
            sample_edge();
            if (ROTATING_CALLER && delay_older_write) begin
                // Leave positions for the two good frames and the empty abort.
                // After cleanup, its descriptor is the only old-free choice.
                int filler_frames = int'(observed.settled.pool.free_desc) - 3;
                for (int i = 0; i < filler_frames; i++) begin
                    send_tail(WATCHED, 0, 60, plan, 32 + i, 0, 0);
                    wait_old_owner(0, plan.tag_seed ^ 16'(32 + i), 0);
                end
                if (observed.settled.pool.free_desc != 3)
                    `uvm_fatal("DISPOSITION_ORDER", "The rotating caller did not reach the three-descriptor setup")
            end
            for (int beat = 0; beat < 8; beat++) begin
                if (delay_older_write)
                    offers[0] = wire_word(60, beat, plan, 2, 0, 0);
                offers[WATCHED] = wire_word(60, beat, plan, 0, 0, CLASS_COUNT);
                sample_edge();
            end
            offers = '0;
            offers[WATCHED] = wire_word(60, 0, plan, 1, 0, CLASS_COUNT);
            offers[WATCHED].beat.last = 1;
            sample_edge();
            offers = '0;
            sample_edge();
            if (!observed.pins.abort_mark[WATCHED].present || observed.pins.abort_mark[WATCHED].assigned_cells != 0 ||
                !observed.pins.ram_write.present || observed.pins.write_grant.ingress_port != (delay_older_write ? 0 : WATCHED))
                `uvm_fatal("DISPOSITION_ORDER", "The younger abort or the planned physical write did not occur")
            abort_descriptor = observed.pins.abort_mark[WATCHED].descriptor;
            if (delay_older_write)
                offers[WATCHED] = wire_word(60, 0, plan, 3, 0, CLASS_COUNT);
            sample_edge();
            if (!observed.pins.cleanup.done || observed.pins.cleanup.descriptor != abort_descriptor ||
                observed.pins.status_pop[WATCHED] || observed.pins.pulse[WATCHED].valid)
                `uvm_fatal("DISPOSITION_ORDER", "Cleanup missed the older unread disposition")

            if (delay_older_write) begin
                offers[WATCHED] = wire_word(60, 1, plan, 3, 0, CLASS_COUNT);
                sample_edge();
                if (!observed.pins.installed_owner[WATCHED].present ||
                    observed.pins.installed_owner[WATCHED].descriptor != abort_descriptor ||
                    observed.pins.status_pop[WATCHED] || observed.pins.pulse[WATCHED].valid ||
                    !observed.pins.publication.present || observed.pins.publication.ingress_port != WATCHED ||
                    observed.pins.publication.tag_value != plan.tag_seed)
                    `uvm_fatal("DISPOSITION_ORDER", "Descriptor reuse did not precede the older disposition")
                `uvm_info("DISPOSITION_ORDER", $sformatf("reuse_edge=%0d descriptor=%0d older_tag=%0d",
                          observed.pins.pre_edge, abort_descriptor, plan.tag_seed), UVM_LOW)
                send_tail(WATCHED, 2, 60, plan, 3, 0, CLASS_COUNT);
            end else begin
                if ($countones(observed.pins.status_ready_write[WATCHED]) != 2 ||
                    !observed.pins.publication.present || observed.pins.publication.ingress_port != WATCHED ||
                    observed.pins.publication.tag_value != plan.tag_seed)
                    `uvm_fatal("DISPOSITION_ORDER", "Publication and cleanup did not complete two old records")
                `uvm_info("DISPOSITION_ORDER", $sformatf("dual_completion_edge=%0d depth=%0d mask=%h",
                          observed.pins.pre_edge, observed.pins.old.status_depth[WATCHED],
                          observed.pins.status_ready_write[WATCHED]), UVM_LOW)
            end
            stop_when_drained(ROTATING_CALLER && delay_older_write ? populated_drain_bound() : 96);
        endtask

        task body();
            epoch(0);
            epoch(1);
        endtask
    endclass

    class ingress_admission_boundaries extends ingress_targeted_workload;
        function new(string name = "ingress_admission_boundaries");
            super.new(name);
        endfunction

        task reject_header(int lane, int destination, int traffic_class, int length, disposition_code_t reason,
                           ingress_ecn_plan plan, int ordinal);
            ingress_t header;
            header = wire_word(length, 0, plan, ordinal, 0);
            header.metadata.destination = 8'(destination);
            header.metadata.traffic_class = 8'(traffic_class);
            header.beat.last = 1;
            header.beat.keep = 0;
            offers[lane] = header;
            sample_edge('1);
            offers = '0;
            sample_edge('1);
            if (!observed.pins.decision[0].present || int'(observed.pins.decision[0].ingress_port) != lane ||
                observed.pins.decision[0].header != header.metadata || observed.pins.decision[0].reason != reason ||
                observed.pins.reserve[0].present || observed.pins.abort_mark[lane].present)
                `uvm_fatal("ADMISSION_BOUNDARIES", $sformatf("Wrong raw-boundary result dest=%0d class=%0d length=%0d lane=%0d",
                           destination, traffic_class, length, lane))
        endtask

        task raw_fields(ingress_ecn_plan plan);
            int probes;
            begin_targets();
            sample_edge('1);
            for (int lane = 0; lane < ports; lane++) begin
                send_tail(lane, 0, 60, plan, lane, 0, ports * CLASS_COUNT - 1);
                wait_old_owner(ports * CLASS_COUNT - 1, plan.tag_seed ^ 16'(lane), 0);
                reject_header(lane, ports-1, CLASS_COUNT-1, 0, BAD_LENGTH, plan, probes++);
                reject_header(lane, ports, CLASS_COUNT, 0, BAD_ROUTE, plan, probes++);
                for (int raw = ports; raw < 256; raw++)
                    reject_header(lane, raw, CLASS_COUNT-1, 60, BAD_ROUTE, plan, probes++);
                for (int raw = CLASS_COUNT; raw < 256; raw++)
                    reject_header(lane, ports-1, raw, 60, BAD_ROUTE, plan, probes++);
            end
            stop_when_drained(128);
            `uvm_info("ADMISSION_BOUNDARIES", $sformatf("raw_rejections=%0d lanes=%0d", probes, ports), UVM_LOW)
        endtask

        task cleanup_prefix(ingress_ecn_plan plan, int available);
            int cells_to_hold, ordinal;
            int unsigned abort_descriptor;
            begin_targets();
            sample_edge();
            cells_to_hold = capacity - 2 - available;
            while (cells_to_hold != 0) begin
                int frame_cells = cells_to_hold < max_frame/64 ? cells_to_hold : max_frame/64;
                send_tail(0, 0, 64*frame_cells, plan, ordinal, 0, 0);
                wait_old_owner(0, plan.tag_seed ^ 16'(ordinal), 0);
                ordinal++;
                cells_to_hold -= frame_cells;
            end
            for (int beat = 0; beat < 8; beat++) begin
                offers[0] = wire_word(128, beat, plan, 512, 0, 0);
                sample_edge();
            end
            offers = '0;
            repeat (2) sample_edge();
            offers[0] = wire_word(128, 8, plan, 512, 0, 0);
            offers[0].beat.last = 1;
            offers[0].beat.keep = 0;
            sample_edge();
            offers = '0;
            for (int p = 1; p < ports; p++)
                offers[p] = wire_word(60, 0, plan, 768 + p, 0, p * CLASS_COUNT);
            sample_edge();
            if (!observed.pins.abort_mark[0].present || observed.pins.abort_mark[0].assigned_cells != 1)
                `uvm_fatal("ADMISSION_BOUNDARIES", "The old abort did not own one physically written cell")
            abort_descriptor = observed.pins.abort_mark[0].descriptor;
            offers = '0;
            sample_edge();
            if (!observed.pins.cleanup.has_cell || !observed.pins.cleanup.done ||
                observed.pins.cleanup.descriptor != abort_descriptor || observed.pins.cleanup.released != 2 ||
                int'(observed.pins.old.pool.unreserved) != available)
                `uvm_fatal("ADMISSION_BOUNDARIES", "The prefix did not meet its old credit and physical cleanup")
            for (int rank = 0; rank < ports-1; rank++) begin
                if (!observed.pins.decision[rank].present ||
                    int'(observed.pins.decision[rank].ingress_port) != rank+1 ||
                    observed.pins.decision[rank].reason != (rank < available ? COMMITTED : NO_CELLS) ||
                    observed.pins.reserve[rank].present != (rank < available))
                    `uvm_fatal("ADMISSION_BOUNDARIES", "Dense admission used credit from the same physical cleanup edge")
            end
            `uvm_info("ADMISSION_BOUNDARIES", $sformatf("cleanup_edge=%0d old_unreserved=%0d grants=%0d returned_cell=%0d",
                      observed.pins.pre_edge, available, available, observed.pins.cleanup.cell_id), UVM_LOW)
            for (int beat = 1; beat < 8; beat++) begin
                for (int p = 1; p < ports; p++)
                    offers[p] = wire_word(60, beat, plan, 768 + p, 0, p * CLASS_COUNT);
                sample_edge();
            end
            offers = '0;
            stop_when_drained(populated_drain_bound());
        endtask

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'h8f32;
            plan.payload_seed = 32'h657a418b;
            raw_fields(plan);
            cleanup_prefix(plan, 0);
            cleanup_prefix(plan, ports == 2 ? 1 : 2);
        endtask
    endclass

    class ingress_admission_arithmetic extends ingress_targeted_workload;
        function new(string name = "ingress_admission_arithmetic");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int length;
            bit alpha_case, neighbor;
            alpha_case = workload_name inside {"alpha_rounding", "alpha_rounding_neighbor"};
            neighbor = workload_name inside {"alpha_rounding_neighbor", "protected_minimum_neighbor"};
            length = alpha_case || neighbor ? 60 : 65;
            plan.tag_seed = 16'hba08;
            plan.payload_seed = 32'h31dace49;
            if (capacity != 16)
                `uvm_fatal("ADMISSION_ARITHMETIC", "The directed thresholds use the 16-cell pool")
            begin_targets();
            current_policy.dynamic_policy = 1;
            current_policy.minimum[0] = 11'(!alpha_case);
            current_policy.alpha[0] = alpha_case && !neighbor ? 13'd18 : 13'd19;
            current_policy.alpha[1] = 13'd256;
            sample_edge();
            if (alpha_case) begin
                send_tail(0, 0, 60, plan, 1, 0, 1);
                wait_old_owner(1, plan.tag_seed ^ 16'd1, 0);
            end
            offers[0] = wire_word(length, 0, plan, 2, 0, 0);
            if (!neighbor)
                offers[0].beat.last = 1;
            sample_edge();
            offers[0] = neighbor ? wire_word(length, 1, plan, 2, 0, 0) : ingress_t'('0);
            sample_edge();
            if (!observed.pins.decision[0].present || observed.pins.decision[0].qid != 0 ||
                observed.pins.old.pool.unreserved != (alpha_case ? 15 : 16) ||
                observed.pins.reserve[0].present != (!alpha_case || neighbor) ||
                observed.pins.discard[0] != !neighbor)
                `uvm_fatal("ADMISSION_ARITHMETIC", "The source missed its frozen arithmetic boundary")
            if (neighbor)
                send_tail(0, 2, length, plan, 2, 0, 0);
            else if (!alpha_case) begin
                repeat (8)
                    sample_edge();
                send_tail(0, 0, 60, plan, 3, 0, 1);
            end
            stop_when_drained(96);
        endtask
    endclass

    class ingress_shutdown_hold extends ingress_targeted_workload;
        function new(string name = "ingress_shutdown_hold");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'h724c;
            plan.payload_seed = 32'ha5190d68;
            begin_targets();
            sample_edge();
            send_tail(0, 0, 60, plan, 0, 0, 0);
            wait_old_owner(0, plan.tag_seed, 0);
            repeat (4)
                sample_edge();
            stop_when_drained(96);
        endtask
    endclass

    class ingress_ecn_sample_edge extends ingress_targeted_workload;
        function new(string name = "ingress_ecn_sample_edge");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int younger_queue;
            plan.tag_seed = 16'ha12d;
            plan.payload_seed = 32'hc1ef29b8;
            younger_queue = workload_name == "ecn_credit_neighbor" ? CLASS_COUNT : 0;
            begin_targets();
            current_policy.ecn_enable[0] = 1;
            current_policy.threshold[0] = 2;
            sample_edge('1);
            send_tail(0, 0, 60, plan, 0, 2'b10, 0);
            sample_edge('1);
            offers[1] = wire_word(60, 0, plan, 1, 0, younger_queue);
            sample_edge('1);
            offers[1] = wire_word(60, 1, plan, 1, 0, younger_queue);
            sample_edge('1);
            if (!observed.pins.publication.present || observed.pins.publication.qid != 0 ||
                observed.pins.publication.original_ecn != 2'b10 || observed.pins.publication.mark ||
                observed.pins.old.pool.held[0] != 1 || !observed.pins.reserve[0].present ||
                int'(observed.pins.reserve[0].qid) != younger_queue ||
                observed.settled.pool.held[0] != 11'(younger_queue == 0 ? 2 : 1))
                `uvm_fatal("ECN_SAMPLE_EDGE", "The stimulus missed its old and settled held-credit boundary")
            send_tail(1, 2, 60, plan, 1, 0, younger_queue);
            stop_when_drained(96);
        endtask
    endclass

    class ingress_composition_overlaps extends ingress_targeted_workload;
        bit component_responder;

        function new(string name = "ingress_composition_overlaps");
            super.new(name);
        endfunction

        task lookup_epoch(ingress_ecn_plan plan, int phase_offset);
            int tx_start;
            begin_targets();
            sample_edge('1);
            if (component_responder) begin
                send_tail(0, 0, 65, plan, 2, 0, 0);
                wait_old_owner(0, plan.tag_seed ^ 16'd2, 0);
                sample_edge();
            end else if (ports == 2) begin
                // The first binding consumes the full queue-zero bucket.
                // The next 65-byte binding must wait for 33 refill edges.
                send_tail(0, 0, max_frame, plan, 1, 0, 0);
                wait_old_owner(0, plan.tag_seed ^ 16'd1, 0);
                sample_edge('1);
                if (!physical_sink.pins.dispatch[0].present || physical_sink.pins.dispatch[0].qid != 0)
                    `uvm_fatal("LOOKUP_SETUP", "The warm-up frame did not debit the shaped queue")
                send_tail(1, 0, 65, plan, 2, 0, 0);
                repeat (phase_offset - 9)
                    sample_edge('1);
            end else
                tx_start = phase_offset - 7;

            // RX0 commits two words before its early TLAST. RX1 appends
            // a different chain while the old abort head is being reclaimed.
            for (int tick = 0; tick <= 24; tick++) begin
                offers = '0;
                if (tick < 16)
                    offers[0] = wire_word(192, tick, plan, 3, 0, 1);
                if (tick == 17) begin
                    offers[0] = wire_word(192, 16, plan, 3, 0, 1);
                    offers[0].beat.last = 1;
                end
                if (tick inside {[9:17]})
                    offers[1] = wire_word(65, tick - 9, plan, 4, 0, CLASS_COUNT);
                if (!component_responder && ports == 4 && tick >= tx_start && tick < tx_start + 9)
                    offers[2] = wire_word(65, tick - tx_start, plan, 2, 0, 0);
                sample_edge(component_responder ? (tick == 19 ? 4'b0001 : '0) : '1);
            end
            stop_when_drained(128);
        endtask

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'h29d3;
            plan.payload_seed = 32'h68b3d92f;
            if (workload_name == "publication_singleton") begin
                begin_targets();
                sample_edge('1);
                for (int beat = 0; beat < 8; beat++) begin
                    offers[0] = wire_word(60, beat, plan, 0, 0, 1);
                    offers[1] = wire_word(60, beat, plan, 1, 0, 1);
                    sample_edge('1);
                end
                offers = '0;
                stop_when_drained(96);
            end else if (component_responder)
                lookup_epoch(plan, 0);
            else
                for (int phase_offset = 11; phase_offset <= 18; phase_offset++)
                    lookup_epoch(plan, phase_offset);
        endtask
    endclass

    class ingress_reset_staging_reuse extends ingress_targeted_workload;
        function new(string name = "ingress_reset_staging_reuse");
            super.new(name);
        endfunction

        task epoch(bit completed_and_partial);
            ingress_ecn_plan plan = new;
            publication_t old_owner, new_owner;
            logic [511:0] old_bytes;
            plan.publisher = 0;
            plan.egress = 0;
            plan.traffic_class = 0;
            plan.tag_seed = 16'h5bc3;
            plan.payload_seed = 32'h04a37e15;
            begin_targets();
            sample_edge();
            send_tail(0, 0, 60, plan, 1, 0);
            sample_edge();
            sample_edge();
            if (!observed.pins.ram_write.present)
                `uvm_fatal("RESET_STAGING_REUSE", "The retained frame never wrote its old physical cell")
            old_bytes = observed.pins.ram_write.data;
            wait_old_owner(0, plan.tag_seed ^ 16'd1, 0);
            old_owner = observed.pins.publication;

            if (completed_and_partial) begin
                for (int beat = 0; beat < 8; beat++) begin
                    offers[0] = wire_word(192, beat, plan, 2, 0, 0);
                    if (beat == 7)
                        offers[1] = wire_word(60, 0, plan, 3, 0, CLASS_COUNT);
                    sample_edge();
                end
                offers = '0;
                sample_edge();
                if (!observed.pins.assembly_close[0] || !observed.pins.assembly_write[1] ||
                    observed.pins.assembly_close[1] || observed.settled.stage_depth[0] != 1 ||
                    observed.settled.stage_depth[1] != 1)
                    `uvm_fatal("RESET_STAGING_REUSE", "Reset did not intersect complete and partial staged cells")
            end else begin
                offers[0] = wire_word(60, 0, plan, 2, 0, 0);
                sample_edge();
                offers = '0;
                sample_edge();
                if (!observed.pins.assembly_write[0] || observed.pins.assembly_close[0] ||
                    observed.settled.stage_depth[0] != 1)
                    `uvm_fatal("RESET_STAGING_REUSE", "Reset did not intersect a partial-only staged cell")
            end

            begin_targets();
            sample_edge();
            plan.payload_seed ^= 32'h823df6a9;
            send_tail(0, 0, 60, plan, 1, 0);
            sample_edge();
            sample_edge();
            if (!observed.pins.ram_write.present || observed.pins.ram_write.data[479:0] == old_bytes[479:0])
                `uvm_fatal("RESET_STAGING_REUSE", "The successor did not write changed payload bytes")
            wait_old_owner(0, plan.tag_seed ^ 16'd1, 0);
            new_owner = observed.pins.publication;
            if (new_owner.descriptor != old_owner.descriptor || new_owner.first_cell != old_owner.first_cell ||
                new_owner.tag_value != old_owner.tag_value)
                `uvm_fatal("RESET_STAGING_REUSE", "The successor did not reuse the descriptor, address and tag")
            stop_when_drained(96);
        endtask

        task body();
            epoch(0);
            epoch(1);
        endtask
    endclass

    class ingress_reset_pending_grant extends ingress_targeted_workload;
        function new(string name = "ingress_reset_pending_grant");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            publication_t old_owner, new_owner;
            logic [511:0] old_bytes;
            plan.tag_seed = 16'hb930;
            plan.payload_seed = 32'h280d718c;
            begin_targets();
            sample_edge();
            send_tail(0, 0, 60, plan, 1, 0, 0);
            sample_edge();
            sample_edge();
            if (!observed.pins.ram_write.present)
                `uvm_fatal("RESET_PENDING_GRANT", "The old frame never wrote its physical cell")
            old_bytes = observed.pins.ram_write.data;
            wait_old_owner(0, plan.tag_seed ^ 16'd1, 0);
            old_owner = observed.pins.publication;
            stop_when_drained(96);

            sample_edge();
            offers[0] = wire_word(60, 0, plan, 1, 0, 0);
            sample_edge();
            if (observed.pins.reserve[0].present || observed.settled.capture_depth[0] != 1 ||
                observed.settled.status_depth[0] != 0 || !observed.next_decision.present ||
                observed.next_decision.ingress_port != 0 || observed.next_decision.header != offers[0].metadata ||
                !observed.next_reservation.present || observed.next_reservation.cells != 1 ||
                !observed.pins.rank_valid[0] || observed.next_reservation.descriptor != int'(observed.pins.rank_id[0]))
                `uvm_fatal("RESET_PENDING_GRANT", "The captured header did not present an uncommitted grant")
            `uvm_info("RESET_PENDING_GRANT", $sformatf("pending_edge=%0d grant_descriptor=%0d prior_descriptor=%0d cell=%0d tag=%0d",
                      observed.settled_edge, observed.next_reservation.descriptor, old_owner.descriptor,
                      old_owner.first_cell, old_owner.tag_value), UVM_LOW)

            offers = '0;
            drive(0, 0, 1, '0);
            if (!observed.pins.reset_assertion || observed.pins.rst_n || observed.pins.reserve[0].present ||
                observed.next_reservation.present || observed.settled.capture_depth[0] != 0 ||
                observed.settled.status_depth[0] != 0)
                `uvm_fatal("RESET_PENDING_GRANT", "The asynchronous reset did not cancel the grant before commit")
            repeat (2)
                drive(0, 0, 0, '0);
            drive(1, 0, 0, '0);
            sample_edge();
            plan.payload_seed ^= 32'h9b4af10d;
            send_tail(0, 0, 60, plan, 1, 0, 0);
            sample_edge();
            sample_edge();
            if (!observed.pins.ram_write.present || observed.pins.ram_write.data[479:0] == old_bytes[479:0])
                `uvm_fatal("RESET_PENDING_GRANT", "The new frame did not replace the old physical bytes")
            wait_old_owner(0, plan.tag_seed ^ 16'd1, 0);
            new_owner = observed.pins.publication;
            if (new_owner.descriptor != old_owner.descriptor || new_owner.first_cell != old_owner.first_cell ||
                new_owner.tag_value != old_owner.tag_value)
                `uvm_fatal("RESET_PENDING_GRANT", "The new frame did not reuse the old descriptor, cell and tag")
            stop_when_drained(96);
        endtask
    endclass

    class ingress_reset_transport_reuse extends ingress_targeted_workload;
        typedef enum {OUTSTANDING_READ, HELD_FINAL_WITH_SUCCESSOR, UNREAD_DISPOSITION} reset_phase_t;
        virtual ingress_transport_if transport;

        function new(string name = "ingress_reset_transport_reuse");
            super.new(name);
        endfunction

        task epoch(reset_phase_t reset_phase);
            ingress_ecn_plan plan = new;
            publication_t old_owner, new_owner;
            logic [511:0] old_bytes;
            bit reached;
            plan.tag_seed = 16'h596c;
            plan.payload_seed = 32'h7fbd52a8;
            begin_targets();
            sample_edge();
            send_tail(0, 0, 60, plan, 1, 0, 0);
            sample_edge();
            sample_edge();
            if (!observed.pins.ram_write.present)
                `uvm_fatal("RESET_TRANSPORT_REUSE", "The old frame did not write physical storage")
            old_bytes = observed.pins.ram_write.data;
            wait_old_owner(0, plan.tag_seed ^ 16'd1, 0);
            old_owner = observed.pins.publication;

            if (reset_phase == UNREAD_DISPOSITION) begin
                reached = observed.pins.status_ready_write[0] != 0 && !observed.pins.pulse[0].valid &&
                    observed.settled.status_depth[0] != 0;
            end else begin
                if (reset_phase == HELD_FINAL_WITH_SUCCESSOR) begin
                    arm_cell_return(0, plan.tag_seed ^ 16'd1, 1);
                    send_tail(1, 0, 65, plan, 2, 0, 0);
                end
                for (int tick = 0; tick < 32 && !reached; tick++) begin
                    sample_edge();
                    if (reset_phase == OUTSTANDING_READ)
                        reached = transport.pins.issue.present && transport.pins.issue.port == 0 &&
                            transport.pins.issue.descriptor == old_owner.descriptor && !transport.pins.capture.present;
                    else
                        reached = transport.pins.issue.present && transport.pins.issue.port == 0 &&
                            transport.pins.issue.descriptor != old_owner.descriptor &&
                            physical_sink.pins.egress[0].valid && physical_sink.pins.egress[0].beat.last &&
                            physical_sink.pins.egress[0].descriptor == old_owner.descriptor &&
                            !physical_sink.pins.egress_ready[0];
                end
            end
            if (!reached)
                `uvm_fatal("RESET_TRANSPORT_REUSE", $sformatf("The selected reset phase did not occur: %s", reset_phase.name()))
            `uvm_info("RESET_TRANSPORT_REUSE", $sformatf("phase=%s edge=%0d descriptor=%0d cell=%0d",
                      reset_phase.name(), observed.pins.pre_edge, old_owner.descriptor, old_owner.first_cell), UVM_LOW)

            begin_targets();
            sample_edge();
            plan.payload_seed ^= 32'hbc687311;
            send_tail(0, 0, 60, plan, 1, 0, 0);
            sample_edge();
            sample_edge();
            if (!observed.pins.ram_write.present || observed.pins.ram_write.data[479:0] == old_bytes[479:0])
                `uvm_fatal("RESET_TRANSPORT_REUSE", "The successor did not replace the old physical payload")
            wait_old_owner(0, plan.tag_seed ^ 16'd1, 0);
            new_owner = observed.pins.publication;
            if (new_owner.descriptor != old_owner.descriptor || new_owner.first_cell != old_owner.first_cell ||
                new_owner.tag_value != old_owner.tag_value)
                `uvm_fatal("RESET_TRANSPORT_REUSE", "Reset did not make the old descriptor and address reusable")
            stop_when_drained(96);
        endtask

        task body();
            epoch(OUTSTANDING_READ);
            epoch(HELD_FINAL_WITH_SUCCESSOR);
            epoch(UNREAD_DISPOSITION);
        endtask
    endclass

    class ingress_multicell_release extends ingress_targeted_workload;
        function new(string name = "ingress_multicell_release");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            bit saw_nonterminal, saw_terminal;
            plan.tag_seed = 16'h9bd7;
            plan.payload_seed = 32'h5617acec;
            begin_targets();
            sample_edge('0);
            for (int beat_index = 0; beat_index < 16; beat_index++) begin
                offers[0] = wire_word(192, beat_index, plan, 0, 2'b0, 0);
                sample_edge('0);
            end
            offers = '0;
            repeat (2) sample_edge('0);
            offers[0] = wire_word(192, 16, plan, 0, 2'b0, 0);
            offers[0].beat.last = 1;
            sample_edge('0);
            offers = '0;
            repeat (12) begin
                sample_edge('0);
                if (observed.pins.abort_mark[0].present && observed.pins.abort_mark[0].assigned_cells != 2)
                    `uvm_fatal("MULTICELL_RELEASE", "The abort must mark exactly two accepted writes")
                if (observed.pins.cleanup_grant && observed.pins.cleanup_ingress == 0 &&
                    observed.pins.cleanup.has_cell) begin
                    saw_nonterminal |= !observed.pins.cleanup.done;
                    saw_terminal |= observed.pins.cleanup.done;
                end
            end
            if (!saw_nonterminal || !saw_terminal)
                `uvm_fatal("MULTICELL_RELEASE", "The physical reclaim and terminal release were not both sampled")
            for (int beat_index = 0; beat_index < 8; beat_index++) begin
                offers[0] = wire_word(64, beat_index, plan, 1, 2'b0, 0);
                sample_edge('1);
            end
            offers = '0;
            stop_when_drained(128);
        endtask
    endclass

    class ingress_abort_cell_reuse extends ingress_targeted_workload;
        function new(string name = "ingress_abort_cell_reuse");
            super.new(name);
        endfunction

        task reuse_epoch(ingress_ecn_plan plan, bit delay_successor);
            abort_t old_owner;
            return_t first_return, last_return;
            write_t successor_write;
            begin_targets();
            sample_edge();
            // Supply the two-cell prefix of a declared three-cell frame.
            for (int beat = 0; beat < 16; beat++) begin
                offers[0] = wire_word(192, beat, plan, 0, 0, 0);
                sample_edge();
            end
            offers = '0;
            repeat (2) sample_edge();
            for (int beat = 0; beat < 7; beat++) begin
                offers[1] = wire_word(60, beat, plan, 1, 0, CLASS_COUNT);
                sample_edge();
            end

            offers = '0;
            offers[0] = wire_word(192, 16, plan, 0, 0, 0);
            offers[0].beat.last = 1;
            if (!delay_successor)
                offers[1] = wire_word(60, 7, plan, 1, 0, CLASS_COUNT);
            sample_edge();
            offers = '0;
            if (delay_successor)
                offers[1] = wire_word(60, 7, plan, 1, 0, CLASS_COUNT);
            sample_edge();
            old_owner = observed.pins.abort_mark[0];
            if (!old_owner.present || old_owner.assigned_cells != 2 || old_owner.reserved_cells != 3)
                `uvm_fatal("ABORT_CELL_REUSE", "Expected a real abort with two written cells and three held credits")

            offers = '0;
            sample_edge();
            first_return = observed.pins.cleanup;
            if (!first_return.has_cell || first_return.done || first_return.cell_id != old_owner.chain_head ||
                first_return.descriptor != old_owner.descriptor || observed.pins.ram_write.present != !delay_successor)
                `uvm_fatal("ABORT_CELL_REUSE", "Expected the first physical return with its descriptor still live")
            if (!delay_successor)
                successor_write = observed.pins.ram_write;

            sample_edge();
            last_return = observed.pins.cleanup;
            if (!last_return.has_cell || !last_return.done || last_return.descriptor != old_owner.descriptor ||
                last_return.cell_id == first_return.cell_id || last_return.released != 3)
                `uvm_fatal("ABORT_CELL_REUSE", "Expected terminal cleanup to return the other cell and original credit")
            if (delay_successor)
                successor_write = observed.pins.ram_write;
            if (!successor_write.present || (successor_write.address == first_return.cell_id) != delay_successor ||
                successor_write.address == last_return.cell_id)
                `uvm_fatal("ABORT_CELL_REUSE", "The old-free allocator missed the checked reuse boundary")
            `uvm_info("ABORT_CELL_REUSE", $sformatf("edge=%0d delayed=%0b reclaimed=%0d terminal=%0d write=%0d desc=%0d",
                observed.pins.pre_edge - longint'(!delay_successor), delay_successor, first_return.cell_id,
                last_return.cell_id, successor_write.address, last_return.descriptor), UVM_LOW)
            stop_when_drained(128);
        endtask

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'h3187;
            plan.payload_seed = 32'hc2845d17;
            reuse_epoch(plan, 0);
            reuse_epoch(plan, 1);
        endtask
    endclass

    class ingress_admission_rank_hole extends ingress_targeted_workload;
        function new(string name = "ingress_admission_rank_hole");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'h4c73;
            plan.payload_seed = 32'hd927a581;
            begin_targets();
            sample_edge('1);
            offers[0] = wire_word(60, 0, plan, 0, 0);
            offers[0].metadata.destination = 8'hff;
            if (workload_name == "admission_precedence")
                offers[0].metadata.length = 0;
            offers[0].beat.last = 1;
            for (int beat = 0; beat < 8; beat++) begin
                offers[1] = wire_word(60, beat, plan, 1, 0, CLASS_COUNT);
                sample_edge('1);
                offers[0] = '0;
            end
            offers = '0;
            stop_when_drained(128);
        endtask
    endclass

    class ingress_mutation_neighbor extends ingress_targeted_workload;
        function new(string name = "ingress_mutation_neighbor");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int lane = ports - 1;
            begin_targets();
            if (workload_name inside {"mutation_idle_disabled", "mutation_idle_run"}) begin
                repeat (8)
                    sample_edge('1, workload_name == "mutation_idle_run");
                if ((active_seen != 0) != (workload_name == "mutation_idle_run"))
                    `uvm_fatal("MUTATION_NEIGHBOR", "Idle neighbor missed its required RUN state")
                sample_edge('1, 0);
                return;
            end

            plan.tag_seed = 16'h6270;
            plan.payload_seed = 32'hc6a18f20;
            sample_edge('1);
            if (workload_name == "mutation_reject_only") begin
                plan.egress = 255;
                offers[lane] = wire_word(60, 0, plan, 0, 0);
                offers[lane].beat.last = 1;
                offers[lane].beat.keep = 8'h01;
                sample_edge('1);
            end else begin
                // Service of the last physical ingress wraps the reset cursor to zero.
                for (int beat = 0; beat < 8; beat++) begin
                    offers[lane] = wire_word(60, beat, plan, 0, 0, lane * CLASS_COUNT);
                    sample_edge('1);
                end
            end
            offers = '0;
            stop_when_drained(128);
        endtask
    endclass

    class ingress_native_minimum_levels extends ingress_targeted_workload;
        function new(string name = "ingress_native_minimum_levels");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'hce82;
            plan.payload_seed = 32'h35a73ec5;
            begin_targets();
            for (int q = 0; q < ports * CLASS_COUNT; q++) begin
                for (int level = 0; level < 2; level++) begin
                    current_policy = defaults();
                    current_policy.dynamic_policy = 1;
                    current_policy.minimum[q] = 11'(capacity - level);
                    sample_edge('0, 0);
                    sample_edge('0);
                    send_tail(q / CLASS_COUNT, 0, 60, plan, q, 0, q);
                    wait_old_owner(q, plan.tag_seed ^ 16'(q), 0);
                    stop_when_drained(96);
                    current_policy = defaults();
                    sample_edge('0, 0);
                end
            end
            `uvm_info("NATIVE_MINIMUM_LEVELS", $sformatf("queues=%0d values=%0d,%0d,0",
                      ports * CLASS_COUNT, capacity, capacity - 1), UVM_LOW)
        endtask
    endclass

    class ingress_native_configuration extends ingress_targeted_workload;
        virtual ingress_schedule_if schedule;

        function new(string name = "ingress_native_configuration");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int queues = ports * CLASS_COUNT;
            begin_targets();
            plan.tag_seed = 16'hc915;
            plan.payload_seed = 32'h5ab0e7d1;
            for (int target = 0; target < queues; target++) begin
                bit phase_b = target[0];
                int lane = target / CLASS_COUNT;
                tm_scheduler_pkg::bucket_config_t bucket = '{1'b1,
                    phase_b ? 20'h80000 : 20'h7ffff, phase_b ? 16'haaaa : 16'h5555};
                // Each setting starts stopped and idle. Only the target queue
                // receives a protected minimum, and it receives the only frame.
                current_policy.dynamic_policy = 1;
                for (int q = 0; q < queues; q++) begin
                    current_policy.limit[q] = 11'(capacity - int'(phase_b));
                    current_policy.minimum[q] = q == target ? 11'(capacity) : '0;
                    current_policy.alpha[q] = phase_b ? 13'd4096 : 13'd4095;
                    current_policy.threshold[q] = 11'(capacity - int'(phase_b));
                    current_policy.ecn_enable[q] = phase_b;
                    schedule.queues[q] = '{phase_b ? 13'd4096 : 13'd4095, bucket};
                end
                for (int p = 0; p < ports; p++)
                    schedule.ports[p] = '{phase_b ? STRICT_DRR : PURE_DRR, 2'(target % CLASS_COUNT), bucket};
                sample_edge('1, 0);
                sample_edge('1);
                for (int beat = 0; beat < 8; beat++) begin
                    offers[lane] = wire_word(60, beat, plan, target, 2'b01, target);
                    sample_edge('1);
                end
                offers = '0;
                stop_when_drained(128);
            end
            current_policy = defaults();
            // Every queue and port was shaped during the sweep. Commit the
            // disabled configuration on a stopped, drained edge as well.
            for (int q = 0; q < queues; q++)
                schedule.queues[q].bucket.enabled = 0;
            for (int p = 0; p < ports; p++)
                schedule.ports[p].bucket.enabled = 0;
            sample_edge('1, 0);
        endtask
    endclass

    class ingress_staging_geometry extends ingress_targeted_workload;
        virtual ingress_transport_if transport;

        function new(string name = "ingress_staging_geometry");
            super.new(name);
        endfunction

        task partial_behind_closed(ingress_ecn_plan plan, int target);
            int prime = (target + 1) % ports;
            int retained = ports == 2 ? 1 : 2;
            begin_targets();
            sample_edge();
            send_tail(prime, 0, 60, plan, ports, 0, prime * CLASS_COUNT);
            wait_old_owner(prime * CLASS_COUNT, plan.tag_seed ^ 16'(ports), 0);
            for (int beat = 0; beat < 9; beat++) begin
                for (int p = 0; p < ports; p++)
                    offers[p] = wire_word(65, beat, plan, p, 0, p * CLASS_COUNT);
                sample_edge();
            end
            for (int beat = 0; beat < 8; beat++) begin
                for (int p = 0; p < ports; p++)
                    offers[p] = wire_word(60, beat, plan, 16 + p, 0, p * CLASS_COUNT);
                sample_edge();
                if (beat == 1) begin
                    if (int'(observed.pins.old.stage_depth[target]) != retained ||
                        !observed.pins.assembly_write[target] || observed.pins.assembly_close[target] ||
                        int'(observed.settled.stage_depth[target]) != retained + 1 ||
                        !observed.pins.ram_write.present || int'(observed.pins.write_grant.ingress_port) == target)
                        `uvm_fatal("STAGING_GEOMETRY", "A new partial cell did not follow the old completed cells")
                    `uvm_info("STAGING_GEOMETRY", $sformatf("lane=%0d edge=%0d closed=%0d partial=1",
                              target, observed.pins.pre_edge, retained), UVM_LOW)
                end
            end
            offers = '0;
            stop_when_drained(192);
        endtask

        task fragmented_descending_chain(ingress_ecn_plan plan);
            int unsigned retired_cell, first_cell;
            begin_targets();
            sample_edge();
            send_tail(0, 0, 60, plan, 64, 0, 0);
            wait_old_owner(0, plan.tag_seed ^ 16'd64, 0);
            retired_cell = observed.pins.publication.first_cell;
            if (physical_sink != null)
                arm_cell_return(0, plan.tag_seed ^ 16'd64, 1);
            if (!ROTATING_CALLER) begin
                send_tail(0, 0, 60, plan, 65, 0, 0);
                wait_old_owner(0, plan.tag_seed ^ 16'd65, 0);
            end
            for (int beat = 0; beat < 8; beat++) begin
                offers[1] = wire_word(128, beat, plan, 66, 0, CLASS_COUNT);
                sample_edge();
            end
            offers = '0;
            repeat (2) sample_edge();
            if (!observed.pins.ram_write.present || observed.pins.write_grant.ingress_port != 1 ||
                observed.pins.write_grant.position != 0)
                `uvm_fatal("STAGING_GEOMETRY", "The fragmented frame did not commit its first cell")
            first_cell = observed.pins.ram_write.address;
            if (ROTATING_CALLER) begin
                send_tail(0, 0, 60, plan, 65, 0, 0);
                wait_old_owner(0, plan.tag_seed ^ 16'd65, 0);
            end
            sample_edge(1);
            if (!observed.pins.pool_return[0].done || observed.pins.pool_return[0].cell_id != retired_cell)
                `uvm_fatal("STAGING_GEOMETRY", "The old head did not free the planned physical address")
            send_tail(1, 8, 128, plan, 66, 0, CLASS_COUNT);
            repeat (2) sample_edge();
            if (!observed.pins.ram_write.present || !observed.pins.link_append.present ||
                observed.pins.link_append.predecessor != first_cell ||
                observed.pins.link_append.successor != observed.pins.ram_write.address ||
                observed.pins.link_append.successor + 1 >= first_cell ||
                (!ROTATING_CALLER && observed.pins.link_append.successor != retired_cell))
                `uvm_fatal("STAGING_GEOMETRY", "The committed chain did not descend across an occupied address")
            `uvm_info("STAGING_GEOMETRY", $sformatf("append_edge=%0d predecessor=%0d successor=%0d",
                      observed.pins.pre_edge, first_cell, observed.pins.link_append.successor), UVM_LOW)
            stop_when_drained(192);
        endtask

        task concurrent_ports(ingress_ecn_plan plan);
            bit reached;
            for (int offset = 1; offset <= 5 && !reached; offset++) begin
                begin_targets();
                sample_edge();
                for (int tick = 0; tick < offset + 14; tick++) begin
                    offers = '0;
                    if (tick < 8)
                        offers[0] = wire_word(60, tick, plan, 80, 0, 0);
                    if (tick >= offset && tick < offset + 8)
                        offers[1] = wire_word(60, tick-offset, plan, 81, 0, CLASS_COUNT);
                    sample_edge();
                    if (transport.pins.issue.present && observed.pins.ram_write.present) begin
                        if (transport.pins.issue.address == observed.pins.ram_write.address)
                            `uvm_fatal("STAGING_GEOMETRY", "Concurrent payload ports used the same live address")
                        reached = 1;
                        `uvm_info("STAGING_GEOMETRY", $sformatf("concurrent_edge=%0d read=%0d write=%0d",
                                  observed.pins.pre_edge, transport.pins.issue.address,
                                  observed.pins.ram_write.address), UVM_LOW)
                    end
                end
                stop_when_drained(96);
            end
            if (!reached)
                `uvm_fatal("STAGING_GEOMETRY", "The legal stagger never coincided at the physical payload ports")
        endtask

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'ha014;
            plan.payload_seed = 32'h793ed23a;
            for (int p = 0; p < ports; p++)
                partial_behind_closed(plan, p);
            fragmented_descending_chain(plan);
            if (transport != null)
                concurrent_ports(plan);
        endtask
    endclass

    class ingress_native_stage_pressure extends ingress_targeted_workload;
        function new(string name = "ingress_native_stage_pressure");
            super.new(name);
        endfunction

        task stage_epoch(ingress_ecn_plan plan, int target);
            int prime_lane;
            begin_targets();
            sample_edge('1);
            prime_lane = (target + ports - 2) % ports;
            for (int beat = 0; beat < 8; beat++) begin
                offers[prime_lane] = wire_word(60, beat, plan, ports, 0, prime_lane * CLASS_COUNT);
                sample_edge('1);
            end
            offers = '0;
            for (int tick = 0; tick < 12; tick++) begin
                sample_edge('1);
                if (observed.pins.ram_write.present)
                    break;
            end
            if (!observed.pins.ram_write.present || int'(observed.pins.write_grant.ingress_port) != prime_lane)
                `uvm_fatal("NATIVE_STAGE_PRESSURE", "The priming frame did not advance the physical write cursor")

            // All lanes close the full prefix together. The target then
            // completes its one-byte tail behind the other lane's old write.
            for (int beat = 0; beat < 9; beat++) begin
                for (int lane = 0; lane < ports; lane++)
                    offers[lane] = wire_word(65, beat, plan, lane, 0, lane * CLASS_COUNT);
                sample_edge('1);
            end
            offers = '0;
            sample_edge('1);
            if (!observed.pins.assembly_close[target] || !observed.pins.ram_write.present ||
                int'(observed.pins.write_grant.ingress_port) == target || observed.settled.stage_depth[target] != 2)
                `uvm_fatal("NATIVE_STAGE_PRESSURE", "The target did not retain both closed cells during a competing write")
            `uvm_info("NATIVE_STAGE_PRESSURE", $sformatf("lane=%0d edge=%0d depth=%0d competing_lane=%0d",
                target, observed.pins.pre_edge, observed.settled.stage_depth[target], observed.pins.write_grant.ingress_port), UVM_LOW)
            stop_when_drained(128);
        endtask

        task body();
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'h43e9;
            plan.payload_seed = 32'hd48b7185;
            for (int target = 0; target < ports; target++)
                stage_epoch(plan, target);
        endtask
    endclass

    class ingress_native_reserved_boundary extends ingress_targeted_workload;
        function new(string name = "ingress_native_reserved_boundary");
            super.new(name);
        endfunction

        task body();
            localparam int THRESHOLD = 8;
            ingress_ecn_plan plan = new;
            plan.tag_seed = 16'hc724;
            plan.payload_seed = 32'h2894c7ed;
            if (ports != 2 || max_frame != 192)
                `uvm_fatal("NATIVE_RESERVED_BOUNDARY", "The eight-credit schedule requires the small profile")
            begin_targets();
            sample_edge();
            for (int beat = 0; beat < 9; beat++) begin
                for (int p = 0; p < ports; p++)
                    offers[p] = wire_word(65, beat, plan, p, 0, p * CLASS_COUNT);
                sample_edge();
            end
            for (int beat = 0; beat < 24; beat++) begin
                for (int p = 0; p < ports; p++)
                    offers[p] = wire_word(192, beat, plan, ports + p, 0, p * CLASS_COUNT);
                sample_edge();
                if (beat == 1) begin
                    if (!observed.pins.ram_write.present || observed.pins.old.pool.reserved_free != 3 ||
                        !observed.pins.reserve[0].present || observed.pins.reserve[0].cells != 3 ||
                        !observed.pins.reserve[1].present || observed.pins.reserve[1].cells != 3 ||
                        observed.settled.pool.reserved_free != THRESHOLD)
                        `uvm_fatal("NATIVE_RESERVED_BOUNDARY", "The overlapping grants did not raise reserved free to eight")
                    `uvm_info("NATIVE_RESERVED_BOUNDARY", $sformatf("edge=%0d reserved=3->%0d",
                              observed.pins.pre_edge, observed.settled.pool.reserved_free), UVM_LOW)
                end
                if (beat == 2) begin
                    if (!observed.pins.ram_write.present || observed.pins.old.pool.reserved_free != THRESHOLD ||
                        observed.settled.pool.reserved_free != THRESHOLD - 1)
                        `uvm_fatal("NATIVE_RESERVED_BOUNDARY", "The next old write did not lower reserved free to seven")
                    `uvm_info("NATIVE_RESERVED_BOUNDARY", $sformatf("edge=%0d reserved=%0d->%0d",
                              observed.pins.pre_edge, observed.pins.old.pool.reserved_free,
                              observed.settled.pool.reserved_free), UVM_LOW)
                end
            end
            offers = '0;
            stop_when_drained(128);
        endtask
    endclass

    class ingress_native_credit_pressure extends ingress_targeted_workload;
        function new(string name = "ingress_native_credit_pressure");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan plan = new;
            int queues[$];
            int frame_index;
            bit threshold_case = workload_name == "native_threshold_pressure";
            if (ports == 2 || threshold_case)
                queues = '{0};
            else
                queues = '{8, 10, 11, 12, 14, 15};
            plan.tag_seed = 16'h2ef3;
            plan.payload_seed = 32'h7a620ca5;
            begin_targets();
            if (threshold_case)
                current_policy.alpha[0] = 13'd4096;
            foreach (queues[i]) begin
                int qid = queues[i];
                int remaining = capacity;
                int cells_per_frame = max_frame / 64;
                bit check_last_reservation = ports > 2 && !threshold_case;
                bit wrote_with_zero_unreserved = 0;
                sample_edge();
                while (remaining != 0) begin
                    int cells = remaining >= cells_per_frame ? cells_per_frame : remaining;
                    int lane = qid % ports;
                    if (check_last_reservation && remaining == cells) begin
                        for (int beat = 0; beat < 8 * cells; beat++) begin
                            offers[lane] = wire_word(64 * cells, beat, plan, frame_index, 0, qid);
                            sample_edge();
                            if (!wrote_with_zero_unreserved && observed.pins.old.pool.unreserved == 0 &&
                                observed.pins.old.pool.reserved_free != 0 && observed.pins.write_accept &&
                                observed.pins.ram_write.present && int'(observed.pins.write_grant.ingress_port) == lane) begin
                                wrote_with_zero_unreserved = 1;
                                `uvm_info("CREDITED_WRITE_AT_ZERO_U", $sformatf("queue=%0d edge=%0d old_reserved=%0d",
                                          qid, observed.pins.pre_edge, observed.pins.old.pool.reserved_free), UVM_LOW)
                            end
                        end
                        offers[lane] = '0;
                        frame_index++;
                    end else begin
                        send_tail(lane, 0, 64 * cells, plan, frame_index++, 0, qid);
                    end
                    remaining -= cells;
                end
                sample_edge();
                if (int'(observed.pins.old.pool.held[qid]) != capacity || observed.pins.old.pool.unreserved != 0)
                    `uvm_fatal("NATIVE_CREDIT_PRESSURE", "The blocked queue did not hold the complete cell pool")
                if (check_last_reservation && !wrote_with_zero_unreserved)
                    `uvm_fatal("CREDITED_WRITE_AT_ZERO_U", "The final primary reservation did not exercise a physical write at old U equal to zero")
                if (threshold_case) begin
                    for (int lane = 0; lane < ports; lane++) begin
                        offers[lane] = wire_word(max_frame, 0, plan, frame_index++, 0, qid);
                        offers[lane].beat.last = 1;
                    end
                    sample_edge();
                    offers = '0;
                    sample_edge();
                    for (int lane = 0; lane < ports; lane++)
                        if (!observed.pins.decision[lane].present || observed.pins.decision[lane].reason != NO_CELLS)
                            `uvm_fatal("NATIVE_THRESHOLD_PRESSURE", "Every full-pool header must reject using old credits")
                end
                stop_when_drained(8 * capacity + 128);
            end
        endtask
    endclass

    function automatic ingress_targeted_workload targeted_ingress(string name);
        case (name)
            "native_minimum_levels": begin
                ingress_native_minimum_levels seq = new;
                return seq;
            end
            "native_configuration": begin
                ingress_native_configuration seq = new;
                return seq;
            end
            "native_stage_pressure": begin
                ingress_native_stage_pressure seq = new;
                return seq;
            end
            "staging_geometry": begin
                ingress_staging_geometry seq = new;
                return seq;
            end
            "native_reserved_boundary": begin
                ingress_native_reserved_boundary seq = new;
                return seq;
            end
            "native_credit_pressure", "native_threshold_pressure": begin
                ingress_native_credit_pressure seq = new;
                return seq;
            end
            "mutation_idle_disabled", "mutation_idle_run", "mutation_reject_only", "mutation_cursor_last": begin
                ingress_mutation_neighbor seq = new;
                return seq;
            end
            "older_write_younger_abort", "older_write_younger_neighbor": begin
                ingress_older_write_younger_frame seq = new;
                return seq;
            end
            "status_metadata_reuse": begin
                ingress_status_metadata_reuse seq = new;
                return seq;
            end
            "status_depth_pressure", "status_full_pressure", "status_double_completion", "native_status_lanes": begin
                ingress_status_depth_pressure seq = new;
                return seq;
            end
            "format_lifetime": begin
                ingress_format_lifetime seq = new;
                return seq;
            end
            "format_reset": begin
                ingress_format_reset seq = new;
                return seq;
            end
            "format_turnover": begin
                ingress_format_turnover seq = new;
                return seq;
            end
            "abort_cell_reuse": begin
                ingress_abort_cell_reuse seq = new;
                return seq;
            end
            "capture_pressure", "capture_pressure_neighbor": begin
                ingress_full_capture_abort seq = new;
                return seq;
            end
            "reset_staging_reuse": begin
                ingress_reset_staging_reuse seq = new;
                return seq;
            end
            "reset_pending_grant": begin
                ingress_reset_pending_grant seq = new;
                return seq;
            end
            "disposition_order": begin
                ingress_disposition_order seq = new;
                return seq;
            end
            "admission_boundaries": begin
                ingress_admission_boundaries seq = new;
                return seq;
            end
            "reset_transport_reuse": begin
                ingress_reset_transport_reuse seq = new;
                return seq;
            end
            "publication_singleton", "three_link_overlap": begin
                ingress_composition_overlaps seq = new;
                return seq;
            end
            "ecn_credit_overlap", "ecn_credit_neighbor": begin
                ingress_ecn_sample_edge seq = new;
                return seq;
            end
            "shutdown_hold": begin
                ingress_shutdown_hold seq = new;
                return seq;
            end
            "alpha_rounding", "alpha_rounding_neighbor", "protected_minimum", "protected_minimum_neighbor": begin
                ingress_admission_arithmetic seq = new;
                return seq;
            end
            "disposition_reuse", "disposition_reuse_neighbor": begin
                ingress_disposition_after_reuse seq = new;
                return seq;
            end
            "returned_credit_overlap", "returned_credit_neighbor": begin
                ingress_returned_credit_boundary seq = new;
                return seq;
            end
            "multicell_release": begin
                ingress_multicell_release seq = new;
                return seq;
            end
            "admission_rank_hole", "admission_precedence": begin
                ingress_admission_rank_hole seq = new;
                return seq;
            end
            "targeted_ecn_directed", "targeted_ecn_random": begin
                ingress_ecn_sequence seq = new;
                return seq;
            end
            "targeted_dynamic_directed", "targeted_dynamic_random": begin
                ingress_dynamic_sequence seq = new;
                return seq;
            end
            "targeted_admission_directed", "targeted_admission_random": begin
                ingress_admission_sequence seq = new;
                return seq;
            end
            "targeted_prefix_directed", "targeted_prefix_random",
            "targeted_primary_prefix_directed", "targeted_primary_prefix_random": begin
                ingress_prefix_sequence seq = new;
                return seq;
            end
            "targeted_reset_directed", "targeted_reset_random": begin
                ingress_reset_sequence seq = new;
                return seq;
            end
            "targeted_overlap_directed", "targeted_overlap_random": begin
                ingress_overlap_sequence seq = new;
                return seq;
            end
            default: return null;
        endcase
    endfunction
