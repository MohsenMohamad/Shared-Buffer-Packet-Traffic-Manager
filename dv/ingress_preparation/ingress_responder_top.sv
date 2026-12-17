module ingress_responder_top;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_responder_pins_pkg::*;
    `include "uvm_macros.svh"

    `include "ingress_responder_agents.svh"
    `include "ingress_responder_equivalence.svh"

    ingress_responder_if #(pool_request_t, pool_response_t) pool0(), pool1();
    ingress_responder_if #(payload_request_t, payload_response_t) payload0(), payload1();

    initial begin
        uvm_config_db #(virtual ingress_responder_if #(pool_request_t, pool_response_t))::set(
            null, "*", "pool0", pool0);
        uvm_config_db #(virtual ingress_responder_if #(pool_request_t, pool_response_t))::set(
            null, "*", "pool1", pool1);
        uvm_config_db #(virtual ingress_responder_if #(payload_request_t, payload_response_t))::set(
            null, "*", "payload0", payload0);
        uvm_config_db #(virtual ingress_responder_if #(payload_request_t, payload_response_t))::set(
            null, "*", "payload1", payload1);
        run_test("ingress_responder_equivalence_test");
    end
endmodule
