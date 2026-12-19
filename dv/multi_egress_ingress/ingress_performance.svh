    class ingress_performance_workload extends ingress_workload;
        int window_end = 11264;
        int lengths[$];

        function new(string name = "performance");
            super.new(name);
        endfunction

        task body();
            int next_frame[PORTS];
            bit pending_source;
            case (workload_name)
                "perf01-60": lengths = '{60};
                "perf01-65": lengths = '{65};
                "perf01-1536": lengths = '{1536};
                "perf01-mixed": lengths = '{60, 65, 1536, 64, 129, 1518, 61, 513};
                default: `uvm_fatal("PERFORMANCE_CONFIG", "Unknown aligned performance sequence")
            endcase
            current_policy = defaults();
            drive(0, 0, 1, '0);
            repeat (2)
                drive(0, 0, 0, '0);
            drive(1, 0, 0, '0);
            drive(1, 1, 0, '1);
            for (int measured_edge = 0; measured_edge < window_end; measured_edge++) begin
                for (int p = 0; p < ports; p++) begin
                    if (sending[p] == null) begin
                        sending[p] = new;
                        sending[p].length = lengths[next_frame[p] % lengths.size()];
                        sending[p].header = '{16'(sending[p].length), 8'((p + 1) % ports), 8'd0,
                                              16'(next_frame[p] % 16), 2'(next_frame[p])};
                        sending[p].data_seed = 32'hde901b24 ^ (32'(p) << 28) ^ 32'(next_frame[p]);
                        sending[p].fault_at = -1;
                        next_frame[p]++;
                    end
                    if (!offers[p].valid)
                        offers[p] = sending[p].offer();
                end
                cycle(measured_edge, 0);
            end
            for (int drain_edge = 0; drain_edge < 16384; drain_edge++) begin
                cycle(drain_edge, 0);
                pending_source = 0;
                for (int p = 0; p < ports; p++)
                    pending_source |= sending[p] != null || offers[p].valid;
                if (!pending_source && idle_seen) begin
                    drive(1, 0, 0, '1);
                    return;
                end
            end
            `uvm_fatal("PERFORMANCE_DRAIN", "Aligned performance traffic did not drain")
        endtask
    endclass

    class ingress_performance_observer extends uvm_subscriber #(ingress_packet_observation);
        localparam int WARMUP = 2048;
        localparam int WINDOW_END = 11264;
        int cycle_number;
        int capture_beats[PORTS], transfer_beats[PORTS];
        int capture_bytes[PORTS], transfer_bytes[PORTS];
        int capture_finals[PORTS], transfer_finals[PORTS];
        int window_capture[PORTS], window_transfer[PORTS];
        int first_missed_edge = -1;
        bit [PORTS-1:0] missed_capture, missed_transfer;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void write(ingress_packet_observation item);
            packet_edge_t edge_sample;
            bit in_window;
            edge_sample = item.sampled;
            if (!edge_sample.active)
                return;
            in_window = cycle_number >= WARMUP && cycle_number < WINDOW_END;
            for (int p = 0; p < PORTS; p++) begin
                bit captured, transferred;
                captured = edge_sample.ingress[p].valid && edge_sample.ingress_ready[p];
                transferred = edge_sample.egress[p].valid && edge_sample.egress_ready[p];
                if (captured) begin
                    capture_beats[p]++;
                    capture_bytes[p] += $countones(edge_sample.ingress[p].beat.keep);
                    capture_finals[p] += int'(edge_sample.ingress[p].beat.last);
                end
                if (transferred) begin
                    transfer_beats[p]++;
                    transfer_bytes[p] += $countones(edge_sample.egress[p].beat.keep);
                    transfer_finals[p] += int'(edge_sample.egress[p].beat.last);
                end
                if (in_window) begin
                    window_capture[p] += int'(captured);
                    window_transfer[p] += int'(transferred);
                    if (!captured || !transferred) begin
                        if (first_missed_edge == -1)
                            first_missed_edge = cycle_number;
                        if (first_missed_edge == cycle_number) begin
                            missed_capture[p] = !captured;
                            missed_transfer[p] = !transferred;
                        end
                    end
                end
            end
            cycle_number++;
        endfunction

        function void verify();
            for (int p = 0; p < PORTS; p++) begin
                int destination;
                destination = (p + 1) % PORTS;
                `uvm_info("PERF01_COUNTS",
                    $sformatf("port=%0d window_in=%0d window_out=%0d all_in=%0d all_out=%0d bytes_in=%0d bytes_out=%0d finals_in=%0d finals_out=%0d",
                        p, window_capture[p], window_transfer[p], capture_beats[p], transfer_beats[p],
                        capture_bytes[p], transfer_bytes[p], capture_finals[p], transfer_finals[p]),
                    UVM_NONE)
                if (capture_beats[p] != transfer_beats[destination] ||
                    capture_bytes[p] != transfer_bytes[destination] ||
                    capture_finals[p] != transfer_finals[destination])
                    `uvm_fatal("PERF01_DRAIN", "Fixed permutation did not reconcile")
            end
            if (cycle_number < WINDOW_END)
                `uvm_fatal("PERF01_WINDOW", "Incomplete scoring window")
            if (first_missed_edge != -1)
                `uvm_fatal("PERF01_RATE", $sformatf("first_edge=%0d missed_capture=%b missed_transfer=%b",
                    first_missed_edge, missed_capture, missed_transfer))
            foreach (window_capture[p])
                if (window_capture[p] != WINDOW_END - WARMUP ||
                    window_transfer[p] != WINDOW_END - WARMUP)
                    `uvm_fatal("PERF01_WINDOW", "Incorrect capture or transfer count")
        endfunction
    endclass
