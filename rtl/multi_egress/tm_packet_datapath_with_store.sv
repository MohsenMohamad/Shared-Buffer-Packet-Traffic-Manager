// Compose the actual packet datapath and the selected synthesizable store.
module tm_packet_datapath_with_store #(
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
) (
    input logic clk, rst_n, run_enable, dynamic_policy,
    input tm_multi_fixed::ingress_t [N_RX-1:0] ingress,
    output logic [N_RX-1:0] ingress_ready,
    output tm_multi_fixed::disposition_t [N_RX-1:0] disposition,
    input admission_policy_t [N_Q-1:0] policy,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input logic [N_TX-1:0] egress_ready,
    output egress_t [N_TX-1:0] egress,
    output logic initialized, running, idle,
    output cell_count_t free_cells, unreserved, reserved_free,
    output desc_count_t free_desc,
    output cell_count_t [N_Q-1:0] held,
    output logic [N_RX-1:0] capture_push,
    output logic [N_RX-1:0][7:0] capture_class,
    output admission_decision_t [N_RX-1:0] decision,
    output queue_publication_t publication
);
`include "tm_multi_validate.svh"

    payload_read_t ram_read;
    payload_write_t ram_write;
    cell_payload_t ram_data;

    tm_packet_datapath #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) datapath (
        .clk, .rst_n, .run_enable, .dynamic_policy, .ingress, .ingress_ready, .disposition,
        .policy, .queue_config, .port_config, .egress_ready, .egress, .initialized, .running, .idle,
        .free_cells, .unreserved, .reserved_free, .free_desc, .held, .capture_push, .capture_class,
        .decision, .publication, .ram_read, .ram_write, .ram_data
    );

    tm_payload_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) store (
        .clk, .read_command(ram_read), .write_command(ram_write), .read_data(ram_data)
    );
endmodule
