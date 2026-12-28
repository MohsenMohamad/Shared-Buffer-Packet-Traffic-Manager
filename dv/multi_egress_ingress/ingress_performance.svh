    class ingress_performance_workload extends ingress_workload;
        localparam int WINDOW_END = 11264;
        int lengths[$], independent_lengths[PORTS][$];
        virtual ingress_packet_observe_if sink_samples;
        int offered_frames[PORTS], first_transfer_count[PORTS];
        bit [PORTS-1:0] held_final_seen;
        bit released_finals;

        function new(string name = "performance");
            super.new(name);
        endfunction

        task load_lengths();
            string path;
            int trace_fd, value;
            if (!$value$plusargs("perf_lengths=%s", path))
                `uvm_fatal("PERFORMANCE_LENGTHS", "Supply the frozen per-ingress length stream")
            trace_fd = $fopen(path, "r");
            if (trace_fd == 0)
                `uvm_fatal("PERFORMANCE_LENGTHS", "Could not open the generated length stream")
            for (int p = 0; p < ports; p++)
                for (int i = 0; i < WINDOW_END / 8 + 1; i++) begin
                    if ($fscanf(trace_fd, "%d", value) != 1 ||
                        !(value inside {60, 64, 65, 72, 129, max_frame}))
                        `uvm_fatal("PERFORMANCE_LENGTHS", "Incomplete or invalid generated length stream")
                    independent_lengths[p].push_back(value);
                end
            if (!$feof(trace_fd) && $fscanf(trace_fd, "%d", value) == 1)
                `uvm_fatal("PERFORMANCE_LENGTHS", "Unexpected suffix in generated length stream")
            $fclose(trace_fd);
        endtask

        function ingress_source_packet next_frame(int p);
            ingress_source_packet packet_source;
            int sequence_number, destination, traffic_class, length_index;
            sequence_number = offered_frames[p];
            offered_frames[p]++;
            destination = (p + 1) % ports;
            traffic_class = 0;
            length_index = sequence_number;
            if (workload_name == "perf-offset")
                length_index += p;
            if (workload_name == "perf-rotate")
                destination = (destination + sequence_number) % ports;
            if (workload_name inside {"perf-incast-short", "perf-incast-long"}) begin
                destination = 0;
                traffic_class = p;
            end
            if (workload_name inside {"perf-queue-shape", "perf-port-shape", "perf-dual-shape"})
                traffic_class = (p + sequence_number) % CLASS_COUNT;

            packet_source = new;
            if (workload_name == "perf-independent") begin
                if (independent_lengths[p].size() == 0)
                    `uvm_fatal("PERFORMANCE_LENGTHS", "An ingress exhausted its generated lengths")
                packet_source.length = independent_lengths[p].pop_front();
            end else
                packet_source.length = lengths[length_index % lengths.size()];
            packet_source.header = '{16'(packet_source.length), 8'(destination), 8'(traffic_class),
                                     16'(sequence_number % 16), 2'(sequence_number)};
            packet_source.data_seed = 32'hde901b24 ^ (32'(p) << 28) ^ 32'(sequence_number);
            packet_source.fault_at = -1;
            if (workload_name == "perf-beat130" && p < 2 && sequence_number % 8 == 7) begin
                packet_source.fault_at = 129;
                packet_source.corruption = 1;
            end
            return packet_source;
        endfunction

        task performance_edge(int edge_number, bit may_start);
            bit [PORTS-1:0] ready;
            ready = '1;
            if (may_start && workload_name == "perf-stall")
                ready[0] = !(edge_number % 256 inside {[32:63]});
            if (may_start && workload_name inside {"perf-queue-shape", "perf-port-shape", "perf-dual-shape"})
                for (int p = 0; p < ports; p++)
                    ready[p] = (edge_number + 13 * p) % 97 < 70;
            if (may_start && workload_name == "perf-held-final" && !released_finals) begin
                if (&held_final_seen && edge_number >= 64)
                    released_finals = 1;
                else
                    for (int p = 0; p < ports; p++)
                        ready[p] = first_transfer_count[p] < 7;
            end
            for (int p = 0; p < ports; p++) begin
                if (sending[p] == null && may_start)
                    sending[p] = next_frame(p);
                if (sending[p] != null && !offers[p].valid)
                    offers[p] = sending[p].offer();
            end
            drive(1, 1, 0, ready);
            for (int p = 0; p < ports; p++) begin
                if (accepted[p]) begin
                    if (offers[p].beat.last)
                        sending[p] = null;
                    else
                        sending[p].beat++;
                    offers[p] = '0;
                end
                if (sink_samples.pins.egress[p].valid) begin
                    if (ready[p])
                        first_transfer_count[p]++;
                    else if (sink_samples.pins.egress[p].beat.last)
                        held_final_seen[p] = 1;
                end
            end
        endtask

        task body();
            bit pending_source;
            case (workload_name)
                "perf01-60", "perf-incast-short", "perf-held-final": lengths = '{60};
                "perf01-65": lengths = '{65};
                "perf01-1536", "perf-incast-long", "perf-beat130": lengths = '{1536};
                "perf-independent": load_lengths();
                "perf-small-max": lengths = '{192};
                default: begin
                    if (ports == 4)
                        lengths = '{60, 65, 1536, 64, 129, 1518, 61, 513};
                    else
                        lengths = '{60, 65, 192, 64, 129, 190, 61, 113};
                end
            endcase
            current_policy = defaults();
            drive(0, 0, 1, '0);
            repeat (2)
                drive(0, 0, 0, '0);
            drive(1, 0, 0, '0);
            drive(1, 1, 0, '1);
            for (int measured_edge = 0; measured_edge < WINDOW_END; measured_edge++)
                performance_edge(measured_edge, 1);

            for (int drain_edge = 0; drain_edge < 65536; drain_edge++) begin
                performance_edge(drain_edge, 0);
                pending_source = 0;
                for (int p = 0; p < ports; p++)
                    pending_source |= sending[p] != null || offers[p].valid;
                if (!pending_source && idle_seen) begin
                    drive(1, 0, 0, '1);
                    return;
                end
            end
            `uvm_fatal("PERFORMANCE_DRAIN", "Performance traffic did not drain")
        endtask
    endclass

    class ingress_performance_observer extends uvm_subscriber #(ingress_packet_observation);
        localparam int WARMUP = 2048;
        localparam int WINDOW_END = 11264;
        string workload;
        int ports, cycle_number;
        int accepted_bindings[PORTS], shaped_dispatches, simultaneous_finals, unaffected_idle;
        int fractional_refills, saturation_events, strict_competitions;
        typedef struct packed {
            longint signed bound_net, delivered_net;
            longint signed minimum_bound, minimum_delivery;
            int prebound_bytes;
        } interval_history_t;
        interval_history_t queue_intervals[QUEUES], port_intervals[PORTS];
        int checked_intervals = 0;
        virtual ingress_schedule_if schedule;
        longint unsigned queue_balance[QUEUES], port_balance[PORTS];
        int queued_length[QUEUES][$];
        int capture_beats[PORTS], transfer_beats[PORTS];
        int capture_bytes[PORTS], transfer_bytes[PORTS];
        int capture_finals[PORTS], transfer_finals[PORTS];
        int window_capture[PORTS], window_transfer[PORTS];
        int first_missed_edge = -1;
        bit [PORTS-1:0] missed_capture, missed_transfer;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            foreach (queue_intervals[q]) queue_intervals[q] = '0;
            foreach (port_intervals[p]) port_intervals[p] = '0;
        endfunction

        function longint unsigned advance_bucket(
            tm_scheduler_pkg::bucket_config_t config_value, longint unsigned balance, int charge
        );
            longint unsigned capacity, debit, refill;
            capacity = 64'(config_value.capacity) << 16;
            debit = 64'(charge) << 16;
            if (!config_value.enabled)
                return 0;
            if (debit > balance)
                `uvm_fatal("PERF_BIND_CREDIT", "A binding exceeded pre-edge shaping tokens")
            refill = balance - debit + 64'(config_value.rate);
            fractional_refills += int'(refill < capacity && config_value.rate[15:0] != 0);
            saturation_events += int'(refill > capacity && balance - debit < capacity);
            return refill < capacity ? refill : capacity;
        endfunction

        function bit head_has_tokens(int port, int queue_id);
            longint unsigned charge;
            if (queued_length[queue_id].size() == 0)
                return 0;
            charge = 64'(queued_length[queue_id][0]) << 16;
            return (!schedule.ports[port].bucket.enabled || charge <= port_balance[port]) &&
                   (!schedule.queues[queue_id].bucket.enabled || charge <= queue_balance[queue_id]);
        endfunction

        function void observe_strict_priority(packet_edge_t sample);
            for (int port = 0; port < ports; port++) begin
                int high_qid, bound_qid;
                bit lower_eligible;
                if (!sample.binding[port].present)
                    continue;
                bound_qid = int'(sample.binding[port].qid);
                if (bound_qid < port * CLASS_COUNT || bound_qid >= (port + 1) * CLASS_COUNT)
                    `uvm_fatal("PERF_STRICT_QUEUE", "Binding queue is outside the observed port")
                high_qid = port * CLASS_COUNT + int'(schedule.ports[port].strict_class);
                lower_eligible = 0;
                for (int q = port * CLASS_COUNT; q < (port + 1) * CLASS_COUNT; q++)
                    lower_eligible |= q != high_qid && head_has_tokens(port, q);
                if (head_has_tokens(port, high_qid)) begin
                    if (bound_qid != high_qid)
                        `uvm_fatal("PERF_STRICT_PRIORITY", "A lower head bound ahead of a token-eligible strict head")
                    strict_competitions += int'(lower_eligible);
                end
                if (queued_length[bound_qid].size() == 0)
                    `uvm_fatal("PERF_STRICT_QUEUE", "A binding has no previously published frame")
                void'(queued_length[bound_qid].pop_front());
            end
            // A publication on this edge is visible to later bindings.
            if (sample.publication.present)
                queued_length[int'(sample.publication.qid)].push_back(int'(sample.publication.length));
        endfunction

        function void observe_bindings(packet_edge_t sample);
            for (int p = 0; p < ports; p++) begin
                int charge;
                charge = sample.binding[p].present ? int'(sample.binding[p].length) : 0;
                if (cycle_number == 0)
                    port_balance[p] = schedule.ports[p].bucket.enabled ?
                                      64'(schedule.ports[p].bucket.capacity) << 16 : 0;
                if (schedule.port_balance[p] != 32'(port_balance[p]))
                    `uvm_fatal("PERF_PORT_BALANCE", "Port token balance differed before binding")
                port_balance[p] = advance_bucket(schedule.ports[p].bucket, port_balance[p], charge);
                accepted_bindings[p] += int'(sample.binding[p].present);
                if (charge != 0 && schedule.ports[p].bucket.enabled)
                    shaped_dispatches++;
            end
            for (int q = 0; q < ports * CLASS_COUNT; q++) begin
                int charge, p;
                p = q / CLASS_COUNT;
                charge = sample.binding[p].present && sample.binding[p].qid == q ?
                         int'(sample.binding[p].length) : 0;
                if (cycle_number == 0)
                    queue_balance[q] = schedule.queues[q].bucket.enabled ?
                                       64'(schedule.queues[q].bucket.capacity) << 16 : 0;
                if (schedule.queue_balance[q] != 32'(queue_balance[q]))
                    `uvm_fatal("PERF_QUEUE_BALANCE", "Queue token balance differed before binding")
                queue_balance[q] = advance_bucket(schedule.queues[q].bucket, queue_balance[q], charge);
                if (charge != 0 && schedule.queues[q].bucket.enabled)
                    shaped_dispatches++;
            end
        endfunction

        function void check_intervals(ref interval_history_t history,
            input tm_scheduler_pkg::bucket_config_t config_value, input int bound_bytes, delivered_bytes);
            longint signed capacity, refill, delivery_start;
            if (config_value.enabled) begin
                capacity = longint'(config_value.capacity) << 16;
                refill = longint'(config_value.rate);
                // Each prefix is bytes in Q16.16 less elapsed refill. The
                // lowest prefix checks all start edges for this end edge.
                if (history.bound_net < history.minimum_bound)
                    history.minimum_bound = history.bound_net;
                delivery_start = history.delivered_net + (longint'(history.prebound_bytes) << 16);
                if (delivery_start < history.minimum_delivery)
                    history.minimum_delivery = delivery_start;
                history.bound_net += (longint'(bound_bytes) << 16) - refill;
                history.delivered_net += (longint'(delivered_bytes) << 16) - refill;
                if (history.bound_net - history.minimum_bound > capacity)
                    `uvm_fatal("PERF_BIND_INTERVAL", "Bound bytes exceeded the interval token budget")
                if (history.delivered_net - history.minimum_delivery > capacity)
                    `uvm_fatal("PERF_DELIVERY_INTERVAL", "Delivery exceeded the token budget and the prebound bytes")
                checked_intervals++;
            end
            history.prebound_bytes += bound_bytes - delivered_bytes;
            if (history.prebound_bytes < 0)
                `uvm_fatal("PERF_DELIVERY_UNBOUND", "Delivery exceeded all bound bytes")
        endfunction

        function void observe_shaped_intervals(packet_edge_t sample);
            int bound_by_queue[QUEUES] = '{default: 0};
            int delivered_by_queue[QUEUES] = '{default: 0};
            for (int port = 0; port < ports; port++) begin
                int bound_bytes = 0;
                int delivered_bytes = 0;
                int qid;
                if (sample.binding[port].present) begin
                    bound_bytes = int'(sample.binding[port].length);
                    qid = int'(sample.binding[port].qid);
                    if (qid < port * CLASS_COUNT || qid >= (port + 1) * CLASS_COUNT)
                        `uvm_fatal("PERF_INTERVAL_QUEUE", "Binding queue is outside its port")
                    bound_by_queue[qid] = bound_bytes;
                end
                if (sample.egress[port].valid && sample.egress_ready[port]) begin
                    delivered_bytes = $countones(sample.egress[port].beat.keep);
                    qid = port * CLASS_COUNT + int'(sample.egress[port].metadata.traffic_class);
                    if (qid < port * CLASS_COUNT || qid >= (port + 1) * CLASS_COUNT)
                        `uvm_fatal("PERF_INTERVAL_QUEUE", "Offered class is outside its port")
                    delivered_by_queue[qid] = delivered_bytes;
                end
                check_intervals(port_intervals[port], schedule.ports[port].bucket, bound_bytes, delivered_bytes);
            end
            for (int qid = 0; qid < ports * CLASS_COUNT; qid++)
                check_intervals(queue_intervals[qid], schedule.queues[qid].bucket,
                                bound_by_queue[qid], delivered_by_queue[qid]);
        endfunction

        function void write(ingress_packet_observation item);
            packet_edge_t edge_sample;
            bit in_window;
            int finals;
            edge_sample = item.sampled;
            if (!edge_sample.active)
                return;
            if (workload == "perf-dual-shape")
                observe_strict_priority(edge_sample);
            observe_bindings(edge_sample);
            if (workload inside {"perf-queue-shape", "perf-port-shape", "perf-dual-shape"})
                observe_shaped_intervals(edge_sample);
            in_window = cycle_number >= WARMUP && cycle_number < WINDOW_END;
            for (int p = 0; p < ports; p++) begin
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
                    finals += int'(edge_sample.egress[p].beat.last);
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
            if (workload == "perf-stall" && in_window && cycle_number % 256 inside {[32:63]} &&
                edge_sample.egress_ready[0] == 0)
                for (int p = 1; p < ports; p++)
                    unaffected_idle += int'(edge_sample.egress_ready[p] && !edge_sample.egress[p].valid);
            simultaneous_finals += int'(finals == ports);
            cycle_number++;
        endfunction

        function void verify();
            bit rate_gate;
            rate_gate = ports == PORTS && workload.substr(0, 6) == "perf01-";
            for (int p = 0; p < ports; p++) begin
                int destination;
                destination = (p + 1) % ports;
                `uvm_info("PERF01_COUNTS",
                    $sformatf("port=%0d window_in=%0d window_out=%0d all_in=%0d all_out=%0d bytes_in=%0d bytes_out=%0d finals_in=%0d finals_out=%0d",
                        p, window_capture[p], window_transfer[p], capture_beats[p], transfer_beats[p],
                        capture_bytes[p], transfer_bytes[p], capture_finals[p], transfer_finals[p]),
                    UVM_NONE)
                if (rate_gate && (capture_beats[p] != transfer_beats[destination] ||
                    capture_bytes[p] != transfer_bytes[destination] ||
                    capture_finals[p] != transfer_finals[destination]))
                    `uvm_fatal("PERF01_DRAIN", "Fixed permutation did not reconcile")
            end
            if (cycle_number < WINDOW_END)
                `uvm_fatal("PERF01_WINDOW", "Incomplete scoring window")
            if (workload == "perf-held-final" && simultaneous_finals == 0)
                `uvm_fatal("PERF_HELD_FINAL", "No simultaneous accepted final beats after the hold")
            if (workload inside {"perf-queue-shape", "perf-port-shape", "perf-dual-shape"} &&
                (shaped_dispatches == 0 || fractional_refills == 0 || saturation_events == 0 || checked_intervals == 0))
                `uvm_fatal("PERF_SHAPING", "Missing charged binding, fractional refill or saturation")
            if (checked_intervals != 0) begin
                foreach (queue_intervals[q])
                    if (queue_intervals[q].prebound_bytes != 0)
                        `uvm_fatal("PERF_DELIVERY_DRAIN", "A shaped workload ended with bound bytes still undelivered")
                `uvm_info("PERF_SHAPE_INTERVALS", $sformatf("workload=%s bucket_edges=%0d", workload, checked_intervals), UVM_LOW)
            end
            if (workload == "perf-dual-shape" && strict_competitions == 0)
                `uvm_fatal("PERF_STRICT_TRIGGER", "No dispatch with eligible strict and lower heads")
            `uvm_info("PERFORMANCE_SUPPLEMENT",
                      $sformatf("workload=%s shaped_dispatches=%0d simultaneous_finals=%0d unaffected_idle=%0d fractional_refills=%0d saturation_events=%0d strict_competitions=%0d",
                                workload, shaped_dispatches, simultaneous_finals, unaffected_idle,
                                fractional_refills, saturation_events, strict_competitions), UVM_NONE)
            if (!rate_gate)
                return;
            if (first_missed_edge != -1)
                `uvm_fatal("PERF01_RATE", $sformatf("first_edge=%0d missed_capture=%b missed_transfer=%b",
                    first_missed_edge, missed_capture, missed_transfer))
            foreach (window_capture[p])
                if (window_capture[p] != WINDOW_END - WARMUP ||
                    window_transfer[p] != WINDOW_END - WARMUP)
                    `uvm_fatal("PERF01_WINDOW", "Incorrect capture or transfer count")
        endfunction
    endclass
