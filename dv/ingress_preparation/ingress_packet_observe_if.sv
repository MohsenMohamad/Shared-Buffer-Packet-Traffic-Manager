interface ingress_packet_observe_if(input bit clk, input bit local_reset_n);
    import ingress_e2e_pkg::*;

    // A passive adapter supplies actual handshakes, committed admissions,
    // publications, queue pops, bindings and TX offers on these pins.
    packet_edge_t pins;
endinterface
