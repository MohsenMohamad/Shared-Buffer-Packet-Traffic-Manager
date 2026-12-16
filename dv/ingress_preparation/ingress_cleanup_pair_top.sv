module ingress_cleanup_pair_top;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_live_fixture_pkg::*;
    import ingress_oracle_pkg::*;

    ingress_live_fixture endpoint;
    ingress_oracle reference;
    policy_t policy;
    ingress_t [PORTS-1:0] offered;
    string first_alarm;
    longint unsigned alarm_edge;
    int trace_file;

    task automatic drive(bit rst_n, bit reset_assertion, bit run_enable);
        edge_t sample;
        string alarm;
        sample = endpoint.advance(rst_n, reset_assertion, run_enable, policy, offered, '0);
        if (trace_file != 0)
            $fdisplay(trace_file, "%h", sample);
        if (first_alarm == "") begin
            alarm = reference.observe(sample);
            if (alarm != "") begin
                first_alarm = alarm;
                alarm_edge = sample.pre_edge;
            end
        end
    endtask

    initial begin
        int limit;
        bit legacy, known_arrival;
        ingress_t bad_header;
        string trace;
        if (!$value$plusargs("limit=%d", limit) || !(limit inside {2, 4}))
            $fatal(1, "Select the two-cell or four-cell static limit");
        legacy = $test$plusargs("legacy");
        known_arrival = $test$plusargs("known_arrival");
        if (known_arrival && limit != 4)
            $fatal(1, "Known-arrival witness needs four credits");
        if ($value$plusargs("record=%s", trace)) begin
            trace_file = $fopen(trace, "w");
            if (trace_file == 0)
                $fatal(1, "Could not record cleanup pair");
        end
        endpoint = new(PRIMARY);
        reference = new(PRIMARY);
        for (int q = 0; q < QUEUES; q++) begin
            policy.limit[q] = 1024;
            policy.threshold[q] = 1;
        end
        drive(0, 1, 0);
        repeat (2)
            drive(0, 0, 0);
        drive(1, 0, 0);
        policy.limit[0] = 11'(limit);
        drive(1, 0, 1);

        // Each source offers one malformed 60-byte header with TLAST and
        // no valid bytes. Capture on edges 5–8 feeds zero-cell marks on
        // edges 6–9. The only fixture perturbation is the first completion.
        bad_header = '0;
        bad_header.valid = 1;
        bad_header.metadata.length = 60;
        bad_header.beat.last = 1;
        endpoint.defer_cleanup_edge = 7;
        if (known_arrival) begin
            // Three owners mark at edge 6. The fourth first captures on
            // edge 6 and actually marks during the edge-7 deferral.
            for (int p = 0; p < 3; p++)
                offered[p] = bad_header;
            drive(1, 0, 1);
            offered = '0;
            offered[3] = bad_header;
            drive(1, 0, 1);
            offered = '0;
        end else begin
            for (int p = 0; p < PORTS; p++) begin
                offered[p] = bad_header;
                drive(1, 0, 1);
                offered[p] = '0;
            end
        end
        repeat (8)
            drive(1, 0, 1);
        if (trace_file != 0)
            $fclose(trace_file);
        if (legacy) begin
            if (first_alarm != "CLEANUP_ACTION" || alarm_edge != 7)
                $fatal(1, "Legacy reproduction mismatch %s at %0d", first_alarm, alarm_edge);
            $display("TM18_CLEANUP_LEGACY_REPRODUCED %s edge=%0d", first_alarm, alarm_edge);
        end else if (known_arrival) begin
            if (first_alarm != "CLEANUP_ACTION" || alarm_edge != 7)
                $fatal(1, "Known arrival mismatch %s at %0d", first_alarm, alarm_edge);
            $display("TM18_CLEANUP_PAIR_PASS known_arrival %s edge=%0d", first_alarm, alarm_edge);
        end else if (limit == 2) begin
            if (first_alarm != "" || reference.finish() != "" || !endpoint.idle())
                $fatal(1, "Legal limit-2 neighbor failed %s at %0d", first_alarm, alarm_edge);
            $display("TM18_CLEANUP_PAIR_PASS limit=2");
        end else begin
            if (first_alarm != "CLEANUP_BOUND" || alarm_edge != 10)
                $fatal(1, "Deadline qualification mismatch %s at %0d", first_alarm, alarm_edge);
            $display("TM18_CLEANUP_PAIR_PASS limit=4 %s edge=%0d", first_alarm, alarm_edge);
        end
        $finish;
    end
endmodule
