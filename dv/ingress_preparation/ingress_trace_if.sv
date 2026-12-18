interface ingress_trace_if;
    timeunit 1ns;
    timeprecision 1ps;
    import ingress_raw_pkg::*;

    bit clk;
    bit rst_n = 1;
    edge_t pins;
    state_t settled;
    longint unsigned settled_edge;
endinterface
