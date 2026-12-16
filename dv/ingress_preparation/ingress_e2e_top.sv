module ingress_e2e_top;
    timeunit 1ns;
    timeprecision 1ps;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_e2e_pkg::*;

    class fixture_packet;
        int source, destination, traffic_class, descriptor, length;
        int start_edge, publish_edge, bind_edge, offer_edge;
        int sent, salt;
        publication_t committed;

        function new(int source, int destination, int traffic_class, int descriptor, int length,
                     int start_edge, int bind_edge, int offer_edge, int salt);
            this.source = source;
            this.destination = destination;
            this.traffic_class = traffic_class;
            this.descriptor = descriptor;
            this.length = length;
            this.start_edge = start_edge;
            this.publish_edge = start_edge + (length + 7) / 8 + 2;
            this.bind_edge = bind_edge;
            this.offer_edge = offer_edge;
            this.salt = salt;
        endfunction

        function int qid();
            return 4 * destination + traffic_class;
        endfunction

        function stream_beat_t word(int beat_number);
            stream_beat_t result;
            for (int b = 0; b < 8; b++) begin
                result.data[b*8+:8] = 8'(salt * 37 + 19 * beat_number + 11 * b);
                result.keep[b] = beat_number * 8 + b < length;
            end
            result.last = (beat_number + 1) * 8 >= length;
            return result;
        endfunction

        function ingress_t input_word(int beat_number);
            ingress_t result;
            result.valid = 1;
            result.beat = word(beat_number);
            result.metadata = beat_number == 0 ?
                ingress_metadata_t'{16'(length), 8'(destination), 8'(traffic_class),
                                     16'h017c, 2'(salt)} : '1;
            return result;
        endfunction

        function egress_offer_t output_word();
            return '{1, word(sent), '{source, destination, traffic_class, 16'(length),
                               16'h017c, 2'(salt), committed.mark}, descriptor};
        endfunction
    endclass

    fixture_packet traffic[$];
    logic [QUEUES-1:0][10:0] held;
    packet_edge_t wire_values;
    ingress_e2e_scoreboard passive_scoreboard;
    int cycle, first_edge, trace_fd;
    bit clk, local_reset_event;
    string first_alarm;

    always @(posedge clk or posedge local_reset_event) begin
        string alarm;
        if (trace_fd != 0)
            $fdisplay(trace_fd, "%h", wire_values);
        if (first_alarm == "") begin
            alarm = passive_scoreboard.observe(wire_values);
            if (alarm != "") begin
                first_alarm = alarm;
                first_edge = cycle;
            end
        end
        cycle++;
    end

    task automatic sample(packet_edge_t observation);
        wire_values = observation;
        #1ns;
        if (observation.reset_assertion)
            local_reset_event = 1;
        else
            clk = 1;
        #1ns;
        clk = 0;
        local_reset_event = 0;
    endtask

    function automatic packet_edge_t fixture_edge(int phase, bit restarting, int ports);
        packet_edge_t pins;
        pins = '0;
        pins.active = restarting ? phase >= 5 : phase >= 1;
        pins.held = held;
        if (!pins.active)
            return pins;

        for (int p = 0; p < ports; p++)
            pins.ingress_ready[p] = 1;
        pins.egress_ready[0] = restarting || !(phase inside {26, 27, 33, 50});
        pins.egress_ready[1] = restarting || (phase < 52 && phase != 20);
        for (int q = 0; q < ports*4; q++) begin
            pins.policy.ecn_enable[q] = 1;
            pins.policy.threshold[q] = 2;
        end
        foreach (traffic[i]) begin
            fixture_packet packet_source;
            int pos, beats, q, p, out_port;
            packet_source = traffic[i];
            pos = phase - packet_source.start_edge;
            beats = (packet_source.length + 7) / 8;
            q = packet_source.qid();
            p = packet_source.source;
            out_port = packet_source.destination;
            if (pos >= 0 && pos < beats)
                pins.ingress[p] = packet_source.input_word(pos);
            if (pos == 1) begin
                pins.admission[p] = '{1, 1, packet_source.descriptor};
                held[q] += 11'((packet_source.length + 63) / 64);
            end
            if (phase == packet_source.publish_edge) begin
                // The upstream fixture is a legal publication producer.
                // It does not implement TX or give the monitor a packet.
                packet_source.committed = '{
                    1, p, packet_source.descriptor, q, 3 + i * 2,
                    (packet_source.length + 63) / 64, 16'(packet_source.length),
                    16'h017c, 2'(packet_source.salt),
                    pins.held[q] >= 2 && (2'(packet_source.salt) inside {2'b01, 2'b10})
                };
                pins.publication = packet_source.committed;
            end
            if (phase == packet_source.bind_edge) begin
                pins.dispatch[out_port] = '{1, q, packet_source.descriptor};
                pins.binding[out_port] = packet_source.committed;
            end
            if (phase >= packet_source.offer_edge && packet_source.sent < beats) begin
                pins.egress[out_port] = packet_source.output_word();
                if (pins.egress_ready[out_port]) begin
                    packet_source.sent++;
                    if (packet_source.sent % 8 == 0 || packet_source.sent == beats)
                        held[q]--;
                end
            end
        end
        return pins;
    endfunction

    function automatic string qualification_result(string actual, int actual_edge,
                                                   string expected, int expected_edge);
        if (expected == "")
            return "E2E_TRIGGER_MISSING";
        if (actual != expected || actual_edge != expected_edge)
            return "E2E_FIRST_ALARM";
        return "";
    endfunction

    initial begin
        fixture_packet a, b, c, d, e, f, g;
        packet_edge_t pins;
        int profile, ports, high_id, maximum, final_phase, expected_edge;
        string fault, expected, trace;
        profile = PRIMARY;
        void'($value$plusargs("profile=%d", profile));
        void'($value$plusargs("fault=%s", fault));
        if ($value$plusargs("record=%s", trace)) begin
            trace_fd = $fopen(trace, "w");
            if (trace_fd == 0)
                $fatal(1, "Cannot record end-to-end fixture");
        end
        ports = profile == SMALL ? 2 : 4;
        high_id = profile == SMALL ? 7 : 255;
        maximum = profile == SMALL ? 192 : 1536;
        passive_scoreboard = new(profile);
        pins = '0;
        pins.reset_assertion = 1;
        sample(pins);
        // Phase 1 follows two reset clocks, initialization and RUN.
        repeat (4)
            sample('0);

        a = new(0, 0, 0, high_id, 65, 1, 23, 26, 1);
        b = new(1, 1, 0, 2, 60, 3, 15, 18, 2);
        c = new(0, 0, 0, 3, 72, 10, 43, 47, 3);
        d = new(1, 0, 1, 0, 71, 11, 30, 38, 4);
        e = new(0, 0, 0, high_id, 64, 44, 55, 57, 5);
        f = new(1, 1, 2, 2, 69, 36, 49, 52, 6);
        traffic = '{a, b, c, d, e, f};

        final_phase = fault == "drop" ? 37 : 65;
        for (int t = 1; t <= final_phase; t++) begin
            pins = fixture_edge(t, 0, ports);
            if (fault == "early_bind" && t == a.publish_edge) begin
                pins.binding[0] = a.committed;
                pins.dispatch[0] = '{1, 0, a.descriptor};
                expected = "E2E_QUEUE_ORDER";
                expected_edge = cycle;
            end
            if (t == a.bind_edge) begin
                case (fault)
                    "reorder": begin
                        pins.binding[0] = c.committed;
                        pins.dispatch[0].descriptor = c.descriptor;
                        expected = "E2E_QUEUE_ORDER";
                    end
                    "binding_meta": begin
                        pins.binding[0].first_cell++;
                        expected = "E2E_BIND_META";
                    end
                    "missing_bind": begin
                        pins.binding[0].present = 0;
                        expected = "E2E_BIND_PAIR";
                    end
                    default: begin end
                endcase
                if (fault inside {"reorder", "binding_meta", "missing_bind"})
                    expected_edge = cycle;
            end
            if (t == 26) begin
                if (fault == "metadata") begin
                    pins.egress[0].metadata.tag_value++;
                    expected = "E2E_METADATA";
                    expected_edge = cycle;
                end
                if (fault == "misroute") begin
                    pins.egress[1] = pins.egress[0];
                    pins.egress[0] = '0;
                    expected = "E2E_DESTINATION";
                    expected_edge = cycle;
                end
            end
            if (t == 27 && fault == "hold") begin
                pins.egress[0].valid = 0;
                expected = "E2E_HOLD";
                expected_edge = cycle;
            end
            if (t == 29) begin
                case (fault)
                    "bad_data": begin
                        pins.egress[0].beat.data[0] ^= 1;
                        expected = "E2E_BYTES";
                    end
                    "duplicate": begin
                        pins.egress[0].beat = a.word(0);
                        expected = "E2E_BYTES";
                    end
                    "early_last": begin
                        pins.egress[0].beat.last = 1;
                        expected = "E2E_FRAME_BOUNDARY";
                    end
                    default: begin end
                endcase
                if (fault inside {"bad_data", "duplicate", "early_last"})
                    expected_edge = cycle;
            end
            if (t == 37) begin
                case (fault)
                    "missing_last": begin
                        pins.egress[0].beat.last = 0;
                        expected = "E2E_FRAME_BOUNDARY";
                        expected_edge = cycle;
                    end
                    "premature_reuse": begin
                        pins.admission[1].descriptor = high_id;
                        expected = "E2E_DESCRIPTOR";
                        expected_edge = cycle;
                    end
                    "drop": pins.egress[0].valid = 0;
                    default: begin end
                endcase
            end
            sample(pins);
        end
        if (fault != "drop") begin
            pins = '0;
            pins.reset_assertion = 1;
            if (fault == "stale_reset") begin
                pins.egress[1] = f.output_word();
                expected = "E2E_RESET";
                expected_edge = cycle;
            end
            sample(pins);
            held = '0;
            g = new(0, 1, 2, 2, maximum, 5, 8 + (maximum + 7) / 8,
                    12 + (maximum + 7) / 8, 7);
            traffic = '{g};
            for (int t = 1; t <= g.offer_edge + (maximum + 7) / 8; t++) begin
                pins = fixture_edge(t, 1, ports);
                if (fault == "post_reset" && t == 5) begin
                    pins.egress[1] = f.output_word();
                    expected = "E2E_UNBOUND";
                    expected_edge = cycle;
                end
                sample(pins);
            end
        end
        if (trace_fd != 0)
            $fclose(trace_fd);
        if (fault == "drop" && first_alarm == "") begin
            first_alarm = passive_scoreboard.finish();
            first_edge = cycle;
            expected = "E2E_NONEMPTY";
            expected_edge = cycle;
        end
        if (fault == "") begin
            if (first_alarm != "" || passive_scoreboard.finish() != "" ||
                passive_scoreboard.delivered_packets != 6 || passive_scoreboard.canceled_descriptors != 1)
                $fatal(1, "Clean fixture did not reconcile. First alarm %s edge=%0d, delivered=%0d",
                       first_alarm, first_edge, passive_scoreboard.delivered_packets);
            $display("TM18_E2E_CLEAN profile=%0d delivered=6 reset_canceled=1 maximum=%0d", profile, maximum);
        end else if (fault == "missing_trigger") begin
            if (qualification_result(first_alarm, first_edge, expected, expected_edge) != "E2E_TRIGGER_MISSING" ||
                first_alarm != "" || passive_scoreboard.finish() != "")
                $fatal(1, "Missing trigger guard self-test was not isolated");
            $display("TM18_E2E_TRIGGER_GUARD E2E_TRIGGER_MISSING");
        end else begin
            if (qualification_result(first_alarm, first_edge, expected, expected_edge) != "")
                $fatal(1, "Expected %s at %0d, first alarm %s at %0d", expected, expected_edge,
                       first_alarm, first_edge);
            $display("TM18_E2E_DETECTOR %s %s edge=%0d", fault, first_alarm, first_edge);
        end
        $display("TM18_E2E_PASS");
        $finish;
    end
endmodule
