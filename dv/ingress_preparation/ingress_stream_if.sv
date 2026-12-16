interface ingress_stream_if;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;

    int unsigned request_id, answered_id;
    bit reset_assertion, rst_n, run_enable;
    policy_t policy;
    ingress_t [PORTS-1:0] ingress;
    bit [PORTS-1:0] ready, retire_ready;
    bit drained;
endinterface
