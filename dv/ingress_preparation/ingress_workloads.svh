class ingress_random_frame extends uvm_object;
    `uvm_object_utils(ingress_random_frame)
    int maximum_bytes;
    rand int unsigned length, class_selector, lane_selector, fault_selector, style;
    rand bit [31:0] data_seed;
    rand bit [3:0] tag_seed;
    rand bit [1:0] ecn;
    constraint geometry {
        length >= 60;
        length <= maximum_bytes;
        class_selector inside {[0:3]};
        lane_selector inside {[0:3]};
        fault_selector inside {[0:15]};
        style inside {[0:7]};
    }

    function new(string name = "ingress_random_frame");
        super.new(name);
    endfunction
endclass

class ingress_source_packet;
    ingress_metadata_t header;
    int length, fault_at, corruption, beat;
    bit [31:0] data_seed;

    function ingress_t offer();
        ingress_t value;
        value = '0;
        value.valid = 1;
        value.metadata = header;
        if (beat != 0)
            value.metadata = '1;
        for (int b = 0; b < 8; b++) begin
            value.beat.data[b*8 +: 8] = 8'(data_seed >> ((b % 4) * 8)) ^
                                        8'(beat * 19 + b * 13);
            value.beat.keep[b] = beat * 8 + b < length;
        end
        value.beat.last = (beat + 1) * 8 >= length;
        if (beat == fault_at) begin
            case (corruption)
                1: value.beat.keep = 8'h05;
                2: value.beat.last = 1;
                3: value.beat.keep = 8'h00;
                4: value.beat.last = 0;
                5: begin
                    value.beat.keep = 8'h05;
                    value.beat.last = 0;
                end
                6: begin
                    value.beat.keep = 8'h05;
                    value.beat.last = 1;
                end
                default: begin end
            endcase
        end
        return value;
    endfunction
endclass

class ingress_workload extends uvm_sequence #(ingress_clock_step);
    `uvm_object_utils(ingress_workload)
    `uvm_declare_p_sequencer(ingress_virtual_sequencer)
    int ports, capacity, max_frame, active_budget = 4096;
    string workload_name;
    policy_t current_policy;
    ingress_source_packet sending[PORTS];
    ingress_t [PORTS-1:0] offers;
    bit [PORTS-1:0] accepted;
    bit idle_seen;

    function new(string name = "ingress_workload");
        super.new(name);
    endfunction

    task drive(bit rst_n, bit run_enable, bit reset_assertion, bit [PORTS-1:0] tx_ready);
        ingress_source_item source;
        ingress_control_item control_item;
        ingress_local_reset_item reset_item;
        ingress_sink_item sink_item;
        ingress_clock_step step;

        source = new;
        start_item(source, -1, p_sequencer.sources);
        source.offered = offers;
        finish_item(source);

        control_item = new;
        control_item.policy = current_policy;
        control_item.run_enable = run_enable;
        if (p_sequencer.controls != null) begin
            start_item(control_item, -1, p_sequencer.controls);
            finish_item(control_item);
        end else begin
            // The external fixture side drives this interface in the
            // passive control test. The agent only observes resolved pins.
            control_item.validate(p_sequencer.cfg);
            p_sequencer.cfg.signals.external_policy = current_policy;
            p_sequencer.cfg.signals.external_run_enable = run_enable;
        end

        reset_item = new;
        start_item(reset_item, -1, p_sequencer.resets);
        reset_item.rst_n = rst_n;
        reset_item.reset_assertion = reset_assertion;
        finish_item(reset_item);

        sink_item = new;
        start_item(sink_item, -1, p_sequencer.sinks);
        sink_item.retire_ready = tx_ready;
        finish_item(sink_item);

        step = new;
        start_item(step, -1, p_sequencer.clock_steps);
        finish_item(step);
        accepted = step.captured;
        idle_seen = step.drained;
    endtask

    function policy_t defaults();
        policy_t policy;
        policy = '0;
        for (int q = 0; q < ports * CLASS_COUNT; q++) begin
            policy.limit[q] = 11'(capacity);
            policy.threshold[q] = 1;
        end
        return policy;
    endfunction

    task configure();
        current_policy = defaults();
        if (workload_name == "length_sweep")
            return;
        current_policy.dynamic_policy = workload_name == "mixed" ||
                                        (workload_name == "reset_reuse" && $urandom_range(1) != 0) ||
                                        (workload_name == "closure_hazards" && $urandom_range(1) != 0);
        for (int q = 0; q < ports * CLASS_COUNT; q++) begin
            current_policy.ecn_enable[q] = 1;
            current_policy.threshold[q] = 11'($urandom_range(capacity < 8 ? capacity : 8, 1));
            current_policy.minimum[q] = 11'($urandom_range(1));
            case ($urandom_range(7))
                0: current_policy.alpha[q] = 0;
                1: current_policy.alpha[q] = 1;
                2: current_policy.alpha[q] = 64;
                3: current_policy.alpha[q] = 255;
                4: current_policy.alpha[q] = 256;
                5: current_policy.alpha[q] = 257;
                6: current_policy.alpha[q] = 512;
                7: current_policy.alpha[q] = 4096;
            endcase
            if (workload_name == "closure_hazards") begin
                current_policy.ecn_enable[q] = $urandom_range(3) != 0;
                current_policy.minimum[q] = 11'($urandom_range(2));
                current_policy.threshold[q] = 11'($urandom_range(6, 1));
            end
        end
    endtask

    task restart();
        offers = '0;
        foreach (sending[p])
            sending[p] = null;
        current_policy = defaults();
        drive(0, 0, 1, '0);
        repeat (2)
            drive(0, 0, 0, '0);
        drive(1, 0, 0, '0);
        configure();
        drive(1, 1, 0, '0);
    endtask

    function ingress_source_packet new_packet(int p);
        ingress_random_frame shape;
        ingress_source_packet packet_source;
        int destination;
        shape = new;
        shape.maximum_bytes = max_frame;
        if (shape.randomize() != 1)
            `uvm_fatal("RANDOMIZE", "Pinned SV solver could not construct ingress frame shape")
        packet_source = new;
        case (shape.style)
            0: packet_source.length = 60;
            1: packet_source.length = 64;
            2: packet_source.length = 65;
            3: packet_source.length = 129;
            default: packet_source.length = int'(shape.length);
        endcase
        if (workload_name == "scarcity")
            destination = 0;
        else if (workload_name == "contention")
            destination = (p + int'(shape.lane_selector[0])) % ports;
        else
            destination = int'(shape.lane_selector) % ports;
        packet_source.header = '{
            16'(packet_source.length), 8'(destination), 8'(shape.class_selector),
            16'(shape.tag_seed), shape.ecn
        };
        packet_source.data_seed = shape.data_seed;
        packet_source.fault_at = -1;
        if ((workload_name == "malformed" && shape.fault_selector < 12) || shape.fault_selector == 0) begin
            packet_source.corruption = 1 + int'(shape.style % 3);
            case (shape.style)
                0, 1: packet_source.fault_at = 0;
                2, 3: packet_source.fault_at = 3;
                4, 5: packet_source.fault_at = 8;
                default: packet_source.fault_at = (packet_source.length - 1) / 8;
            endcase
        end
        if (workload_name == "closure_hazards") begin
            // Most lanes target the same queue while independent gaps,
            // ECT values and release opportunities remain randomized.
            packet_source.header.destination = shape.lane_selector == 0 ? 8'(p) : 0;
            packet_source.header.traffic_class = shape.class_selector == 0 ? 8'(p) : 0;
            case (shape.style)
                0: packet_source.length = 60;
                1: packet_source.length = 64;
                2: packet_source.length = 65;
                3: packet_source.length = 72;
                4: packet_source.length = 129;
                5: packet_source.length = 137;
                6: packet_source.length = max_frame;
                default: begin end
            endcase
            packet_source.header.length = 16'(packet_source.length);
            packet_source.fault_at = -1;
            case (shape.fault_selector)
                0, 1: begin
                    packet_source.fault_at = 0;
                    packet_source.corruption = 2 + 4 * int'(shape.lane_selector[0]);
                end
                2, 3: begin
                    packet_source.fault_at = 3;
                    packet_source.corruption = 1 + 5 * int'(shape.lane_selector[0]);
                end
                4, 5: if (packet_source.length >= 73) begin
                    packet_source.fault_at = shape.style[0] && packet_source.length >= 137 ? 16 : 8;
                    packet_source.corruption = 1 + int'(shape.lane_selector[0]);
                end
                6, 7, 8, 9: begin
                    packet_source.fault_at = (packet_source.length - 1) / 8;
                    packet_source.corruption = shape.fault_selector == 6 ? 1 :
                                               shape.fault_selector == 7 ? 4 : 5;
                end
                10: packet_source.header.destination = 8'hff;
                11: packet_source.header.length = 0;
                default: begin end
            endcase
        end
        if (workload_name inside {"abort_cancel", "abort_commit"}) begin
            packet_source.length = 129;
            packet_source.header.length = 129;
            packet_source.fault_at = 8;
            packet_source.corruption = 1;
        end
        if (shape.fault_selector == 15 && workload_name == "malformed")
            packet_source.header.destination = 8'hff;
        return packet_source;
    endfunction

    task cycle(int number, bit new_frames);
        bit [PORTS-1:0] sink_ready;
        sink_ready = '0;
        for (int p = 0; p < ports; p++) begin
            if (sending[p] == null && new_frames && $urandom_range(7) < 5)
                sending[p] = new_packet(p);
            if (sending[p] != null && !offers[p].valid &&
                (!new_frames || $urandom_range(7) != 0))
                offers[p] = sending[p].offer();
            sink_ready[p] = !new_frames || ($urandom_range(7) != 0 &&
                (workload_name != "scarcity" || number % 257 > 199) &&
                (workload_name != "contention" || (number + p * 11) % 29 < 11));
        end
        drive(1, 1, 0, sink_ready);
        for (int p = 0; p < ports; p++) begin
            if (accepted[p]) begin
                if (offers[p].beat.last)
                    sending[p] = null;
                else
                    sending[p].beat++;
                offers[p] = '0;
            end
        end
    endtask

    task length_sweep();
        int next_length[PORTS];
        bit all_offered;
        for (int p = 0; p < ports; p++)
            next_length[p] = 60 + p;
        for (int edge_number = 0; edge_number < 65536; edge_number++) begin
            for (int p = 0; p < ports; p++) begin
                if (sending[p] == null && next_length[p] <= max_frame) begin
                    sending[p] = new;
                    sending[p].length = next_length[p];
                    sending[p].header = '{16'(next_length[p]), 8'(p), 8'd0, 16'd3, 2'b01};
                    sending[p].data_seed = 32'hde187d33 ^ (32'(next_length[p]) << 12);
                    sending[p].fault_at = -1;
                    next_length[p] += ports;
                end
            end
            cycle(edge_number, 0);
            all_offered = 1;
            for (int p = 0; p < ports; p++)
                all_offered &= sending[p] == null && next_length[p] > max_frame;
            if (all_offered && idle_seen) begin
                drive(1, 0, 0, '1);
                return;
            end
        end
        `uvm_fatal("LENGTH_SWEEP_DRAIN", "Length sweep did not complete")
    endtask

    task body();
        bit no_source_work;
        restart();
        if (workload_name == "length_sweep") begin
            length_sweep();
            return;
        end
        if (workload_name inside {"abort_cancel", "abort_commit"})
            active_budget = 256;
        for (int i = 0; i < active_budget; i++) begin
            if ((workload_name == "reset_reuse" && (i inside {733, 1829, 3079})) ||
                (workload_name == "closure_hazards" && i > 128 && $urandom_range(1023) == 0))
                restart();
            cycle(i, 1);
        end
        for (int i = 0; i < 16384; i++) begin
            cycle(i, 0);
            no_source_work = 1;
            for (int p = 0; p < ports; p++)
                no_source_work &= sending[p] == null && !offers[p].valid;
            if (idle_seen && no_source_work) begin
                drive(1, 0, 0, '1);
                return;
            end
        end
        `uvm_fatal("LIVE_DRAIN", "Continuous component caller did not drain")
    endtask
endclass

class ingress_workload_counts extends uvm_subscriber #(sampled_edge);
    `uvm_component_utils(ingress_workload_counts)
    int active_edges, frames, grants, rejects, aborts, statuses, resets, max_reserved;
    bit [PORTS-1:0] mid_frame;
    bit published_length[1537];
    int abort_prefix_cancel, abort_prefix_commit;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void write(sampled_edge item);
        edge_t observed;
        observed = item.record;
        if (observed.reset_assertion) begin
            resets++;
            mid_frame = '0;
        end
        if (observed.rst_n && observed.old.initialized && observed.old.running)
            active_edges++;
        for (int p = 0; p < PORTS; p++) begin
            if (observed.capture[p]) begin
                frames += int'(!mid_frame[p]);
                mid_frame[p] = !observed.offered[p].beat.last;
            end
            grants += int'(observed.reserve[p].present);
            rejects += int'(observed.decision[p].present && observed.decision[p].result == 1);
            aborts += int'(observed.abort_mark[p].present);
            statuses += int'(observed.pulse[p].valid);
        end
        if (observed.write_grant.present &&
            observed.abort_mark[observed.write_grant.ingress_port].present &&
            observed.abort_mark[observed.write_grant.ingress_port].descriptor == observed.write_grant.descriptor) begin
            if (observed.write_grant.canceled)
                abort_prefix_cancel++;
            else if (observed.write_accept)
                abort_prefix_commit++;
        end
        if (observed.publication.present && int'(observed.publication.length) <= 1536)
            published_length[int'(observed.publication.length)] = 1;
        if (int'(observed.settled.pool.reserved_free) > max_reserved)
            max_reserved = int'(observed.settled.pool.reserved_free);
    endfunction

    function void verify_abort_prefix(bit canceled);
        if ((canceled && (abort_prefix_cancel == 0 || abort_prefix_commit != 0)) ||
            (!canceled && (abort_prefix_commit == 0 || abort_prefix_cancel != 0)) ||
            statuses != grants + rejects)
            `uvm_fatal("ABORT_PREFIX_BIN", "Missing checked write/abort choice or final disposition")
        `uvm_info("TM18_ABORT_PREFIX", $sformatf("canceled=%0d committed=%0d",
                  abort_prefix_cancel, abort_prefix_commit), UVM_NONE)
    endfunction

    function void verify_length_sweep(int max_frame);
        for (int length = 60; length <= max_frame; length++)
            if (!published_length[length])
                `uvm_fatal("LENGTH_SWEEP_BIN", $sformatf("No checked publication for length %0d", length))
        if (frames != max_frame - 59 || grants != frames || statuses != frames || rejects != 0 || aborts != 0)
            `uvm_fatal("LENGTH_SWEEP_ACCOUNTING", "Length sweep did not reconcile all frames")
        `uvm_info("TM18_LENGTH_SWEEP", $sformatf("checked %0d published lengths end to end", frames), UVM_NONE)
    endfunction

    function void verify(int budget, int canceled_statuses);
        if (active_edges < budget || frames == 0 || grants == 0 ||
            statuses + canceled_statuses != grants + rejects)
            `uvm_fatal("LIVE_ACCOUNTING", "Missing active workload or incomplete status accounting")
        `uvm_info("TM18_WORKLOAD", $sformatf(
            "active_edges=%0d frames=%0d admission_grant=%0d admission_reject=%0d abort=%0d statuses=%0d canceled_statuses=%0d peak_reserved_free=%0d resets=%0d",
            active_edges, frames, grants, rejects, aborts, statuses, canceled_statuses, max_reserved, resets),
            UVM_NONE)
    endfunction
endclass
