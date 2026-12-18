module ingress_signal_fixture(ingress_stream_if stream, ingress_trace_if trace);
    timeunit 1ns;
    timeprecision 1ps;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_live_fixture_pkg::*;

    ingress_live_fixture endpoint;
    initial begin
        int profile;
        string workload_name;
        profile = PRIMARY;
        if ($value$plusargs("workload=%s", workload_name)) begin
            void'($value$plusargs("profile=%d", profile));
            endpoint = new(profile);
            endpoint.cancel_prefix = workload_name == "abort_cancel";
            if (workload_name == "closure_hazards") begin
                int unsigned witness_seed;
                if (!$value$plusargs("closure_seed=%d", witness_seed))
                    $fatal(1, "Closure workload requires its recorded seed");
                endpoint.cancel_prefix = witness_seed % 4 == 1;
                endpoint.allow_full_capture_exchange = witness_seed % 8 != 1;
            end
        end
    end

    // The source/control agent only drives stream. The endpoint owns all
    // sampled events and the independent old and settled views.
    always @(stream.request_id) begin
        edge_t observation;
        if (endpoint != null && stream.request_id != 0) begin
            stream.sampled_run_enable = stream.external_control ? stream.external_run_enable : stream.run_enable;
            stream.sampled_policy = stream.external_control ? stream.external_policy : stream.policy;
            observation = endpoint.advance(stream.rst_n, stream.reset_assertion,
                                           stream.sampled_run_enable, stream.sampled_policy,
                                           stream.ingress, stream.retire_ready);
            trace.pins = observation;
            trace.pins.settled = '0;
            trace.pins.settled_edge = 0;
            stream.ready = observation.ready;
            if (stream.reset_assertion) begin
                trace.rst_n = 1;
                #1ns;
                trace.rst_n = 0;
            end else begin
                trace.rst_n = stream.rst_n;
                #1ns;
                trace.clk = 1;
            end
            #1ns;
            trace.settled = observation.settled;
            trace.settled_edge = observation.settled_edge;
            #3ns;
            trace.clk = 0;
            stream.drained = endpoint.idle();
            stream.answered_id = stream.request_id;
        end
    end
endmodule
