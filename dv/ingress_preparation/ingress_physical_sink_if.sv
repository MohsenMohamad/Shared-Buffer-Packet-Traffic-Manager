interface ingress_physical_sink_if;
    import ingress_raw_pkg::*;
    import ingress_e2e_pkg::*;

    bit clk, reset_n, external_control;
    egress_offer_t [PORTS-1:0] offered;
    bit [PORTS-1:0] agent_ready, caller_ready, ready;

    assign ready = reset_n ? (external_control ? caller_ready : agent_ready) : '0;
endinterface
