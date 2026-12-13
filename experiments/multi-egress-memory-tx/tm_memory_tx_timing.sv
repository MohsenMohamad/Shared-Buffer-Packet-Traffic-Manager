module tm_memory_tx_timing #(
`include "tm_multi_parameters.svh"
    parameter bit BASELINE = 0,
    parameter bit MAP_PAYLOAD = PROFILE == tm_multi_fixed::SMALL,
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
    ,
`define TM_MULTI_ANSI_TYPES
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
) (
    input logic clk, rst_n, initialized, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input queue_publication_t publication,
    input logic [N_TX-1:0] egress_ready,
    input tm_scheduler_pkg::tx_accept_t [N_TX-1:0] external_accept,
    input payload_write_t committed_write,
    input cell_append_t committed_append,
    input cell_lookup_t cleanup_lookup,
    input cell_payload_t external_ram_data,
    output egress_t [N_TX-1:0] egress,
    output cell_id_t cleanup_next,
    output payload_read_t ram_read,
    output payload_write_t ram_write,
    output queue_binding_t [N_TX-1:0] binding, active_owner, next_owner,
    output beat_count_t [N_TX-1:0] remaining,
    output logic [N_TX-1:0] tx_present, tx_final,
    output cell_id_t [N_TX-1:0] tx_cell,
    output qid_t [N_TX-1:0] tx_qid,
    output desc_id_t [N_TX-1:0] tx_desc
);
    if (BASELINE) begin : g_baseline
        tm_scheduler #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) scheduler (
            .clk, .rst_n, .run_enable(run_enable && initialized), .queue_config, .port_config,
            .tx_accept(external_accept), .publication, .published(), .head(), .active(), .depth(),
            .dispatched(), .binding, .select_head(), .running(), .bind_window(), .cursor(),
            .visit_open(), .deficit(), .queue_balance(), .port_balance(), .slot_control(),
            .slot_capture(), .slots(), .active_index(), .active_owner, .next_owner, .remaining
        );
        assign {egress, cleanup_next, ram_read, ram_write,
                tx_present, tx_final, tx_cell, tx_qid, tx_desc} = '0;
    end else begin : g_tx
        cell_payload_t ram_data;
        tm_memory_tx_system #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) system (
            .clk, .rst_n, .initialized, .run_enable, .queue_config, .port_config, .publication,
            .egress_ready, .egress, .committed_write, .committed_append, .cleanup_lookup, .cleanup_next,
            .ram_read, .ram_write, .ram_data, .running(), .binding, .active_owner, .next_owner,
            .remaining, .accept(), .issue(), .capture(), .link_append(), .tx_lookup(), .abort_lookup(),
            .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc
        );

        if (MAP_PAYLOAD) begin : g_payload
            tm_payload_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) payload (
                .clk, .read_command(ram_read), .write_command(ram_write), .read_data(ram_data)
            );
        end else begin : g_external
            assign ram_data = external_ram_data;
        end
    end
endmodule
