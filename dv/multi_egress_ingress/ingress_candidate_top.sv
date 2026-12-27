module ingress_candidate_top #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
    ,
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_ingress_types.svh"
) ();
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_e2e_pkg::*;
    import ingress_candidate_test_pkg::*;
    import ingress_transport_pkg::*;

    logic clk, rst_n = 1;
    ingress_trace_if trace();
    ingress_transport_if transport();
    ingress_schedule_if schedule();
    ingress_stream_if stream();
    ingress_packet_observe_if packets(trace.clk, trace.rst_n);
    ingress_t [N_RX-1:0] ingress;
    egress_t [N_TX-1:0] egress;
    disposition_t [N_RX-1:0] disposition;
    admission_policy_t [N_Q-1:0] policy;
    tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config;
    tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config;
    logic [N_RX-1:0] ingress_ready, capture_push;
    logic [N_RX-1:0][7:0] capture_class;
    logic initialized, running, idle;
    cell_count_t free_cells, unreserved, reserved_free;
    desc_count_t free_desc;
    cell_count_t [N_Q-1:0] held;
    admission_decision_t [N_RX-1:0] decision;
    queue_publication_t publication;

    assign ingress = stream.ingress[N_RX-1:0];
    assign port_config = schedule.ports[N_TX-1:0];
    assign queue_config = schedule.queues[N_Q-1:0];
    for (genvar q = 0; q < N_Q; q++) begin : g_policy
        assign policy[q] = '{
            cell_count_t'(stream.policy.limit[q]), cell_count_t'(stream.policy.minimum[q]),
            stream.policy.alpha[q], stream.policy.ecn_enable[q],
            cell_count_t'(stream.policy.threshold[q])
        };
    end

`ifdef TM20_COMPONENT
    ingress_component_dut #(.PROFILE(PROFILE)) dut (
        .clk, .rst_n, .run_enable(stream.run_enable), .dynamic_policy(stream.policy.dynamic_policy),
        .ingress, .policy, .retire_ready(stream.retire_ready[N_TX-1:0]),
        .ingress_ready, .disposition, .initialized, .running, .idle, .free_cells, .unreserved,
        .reserved_free, .free_desc, .held, .capture_push, .capture_class, .decision, .publication
    );
    `define TM20_DATAPATH dut
`else
`ifdef TM20_EXTERNAL_RAM
    payload_read_t ram_read;
    payload_write_t ram_write;
    cell_payload_t ram_data;

    tm_packet_datapath #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .ram_read, .ram_write, .ram_data,
`define TM20_DATAPATH dut
`else
    tm_packet_datapath_with_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
`define TM20_DATAPATH dut.datapath
`endif
        .clk, .rst_n, .run_enable(stream.run_enable), .dynamic_policy(stream.policy.dynamic_policy),
        .ingress, .ingress_ready, .disposition, .policy, .queue_config, .port_config,
        .egress_ready(stream.retire_ready[N_TX-1:0]), .egress, .initialized, .running,
        .idle, .free_cells, .unreserved, .reserved_free, .free_desc, .held, .capture_push,
        .capture_class, .decision, .publication
    );
`endif

`ifdef TM20_EXTERNAL_RAM
    cell_payload_t memory[N_CELL];
    cell_payload_t response[MEM_RD_LATENCY];
    bit [MEM_RD_LATENCY-1:0] response_due;
    bit [31:0] bubble_id;
    assign ram_data = response_due[MEM_RD_LATENCY-1] ? response[MEM_RD_LATENCY-1] :
                      {16{bubble_id ^ 32'haac347d1}};

    always @(posedge clk) begin
        if (ram_write.enable)
            memory[ram_write.address] <= ram_write.data;
        if (ram_read.enable)
            response[0] <= memory[ram_read.address];
        response_due[0] <= ram_read.enable;
        for (int stage = 1; stage < MEM_RD_LATENCY; stage++) begin
            response[stage] <= response[stage-1];
            response_due[stage] <= response_due[stage-1];
        end
        bubble_id <= bubble_id + 32'h1712abe7;
    end
`endif

    `include "ingress_candidate_observer.svh"
    `undef TM20_DATAPATH

    initial begin
        string workload;
        void'($value$plusargs("workload=%s", workload));
        for (int p = 0; p < N_TX; p++)
            schedule.ports[p] = '{
                mode: workload == "perf-dual-shape" ? STRICT_DRR : PACKET_RR, strict_class: 0,
                bucket: '{workload inside {"perf-port-shape", "perf-dual-shape"}, 20'h28000,
                          16'(MAX_FRAME_BYTES)}
            };
        for (int q = 0; q < N_Q; q++)
            schedule.queues[q] = '{
                quantum: 13'(MAX_FRAME_BYTES),
                bucket: '{(workload inside {"perf-queue-shape", "perf-dual-shape"}) ||
                          (workload == "three_link_overlap" && N_TX == 2 && q == 0),
                          workload == "three_link_overlap" ? 20'h20000 :
                          (q % CLASS_COUNT == 0 ? 20'h18000 : 20'h34000), 16'(MAX_FRAME_BYTES)}
            };

        uvm_config_db #(virtual ingress_schedule_if)::set(null, "*", "schedule", schedule);
        uvm_config_db #(int)::set(null, "*", "profile", PROFILE);
`ifdef TM20_COMPONENT
        uvm_config_db #(bit)::set(null, "*", "component_boundary", 1);
`endif
        uvm_config_db #(int)::set(null, "*", "latency", MEM_RD_LATENCY);
        uvm_config_db #(virtual ingress_transport_if)::set(null, "*", "transport", transport);
        uvm_config_db #(virtual ingress_trace_if)::set(null, "*", "signals", trace);
        uvm_config_db #(virtual ingress_stream_if)::set(null, "*", "streams", stream);
        uvm_config_db #(virtual ingress_packet_observe_if)::set(null, "*", "packet_pins", packets);
        run_test("ingress_candidate_test");
    end
endmodule
