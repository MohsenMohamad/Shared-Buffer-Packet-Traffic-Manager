module ingress_fixture_top;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import ingress_uvm_pkg::*;

    ingress_trace_if signals();
    ingress_stream_if streams();
    ingress_signal_fixture endpoint(streams, signals);
    ingress_physical_sink_if active_physical_sink();
    ingress_physical_sink_if passive_physical_sink();

    assert property (@(posedge signals.clk) !signals.rst_n |-> !signals.pins.write_offer);

    initial begin
        uvm_config_db #(virtual ingress_trace_if)::set(null, "*", "signals", signals);
        uvm_config_db #(virtual ingress_stream_if)::set(null, "*", "streams", streams);
        if ($test$plusargs("physical_sink_equivalence")) begin
            uvm_config_db #(virtual ingress_physical_sink_if)::set(
                null, "*", "active", active_physical_sink);
            uvm_config_db #(virtual ingress_physical_sink_if)::set(
                null, "*", "passive", passive_physical_sink);
            run_test("ingress_physical_sink_test");
        end else
            run_test("ingress_test");
    end
endmodule
