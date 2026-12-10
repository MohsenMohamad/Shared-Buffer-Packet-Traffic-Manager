module scheduler_integration_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
) (
    input logic clk, rst_n, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input tm_scheduler_pkg::tx_accept_t [N_TX-1:0] tx_accept,
    input queue_publication_t publication
);
    import tm_scheduler_pkg::*;

    queue_publication_t published;
    queue_head_t [N_Q-1:0] head;
    queue_dispatch_t [N_TX-1:0] dispatched;
    queue_binding_t [N_TX-1:0] binding;
    tm_queue_pkg::selection_t [N_TX-1:0] selection;
    slot_control_t [N_TX-1:0][FRAME_SLOTS-1:0] controls;
    logic running;

    tm_scheduler #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept, .publication,
        .published, .head, .active(), .depth(), .dispatched, .binding, .select_head(selection),
        .running, .bind_window(), .cursor(), .visit_open(), .deficit(), .queue_balance(),
        .port_balance(), .slot_control(controls), .slot_capture(), .slots(), .active_index(),
        .active_owner(), .next_owner(), .remaining()
    );

    always @(posedge clk) begin
        a_publication_gate: assert (published.present == (rst_n && running && publication.present));
        if (published.present) a_publication_data: assert (published == publication);
        a_scheduler_publication: assert (dut.scheduler.append_present == published.present);
        if (published.present) a_scheduler_qid: assert (dut.scheduler.append_qid == published.qid);
    end

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        qid_t chosen;
        logic pop_old;
        queue_binding_t expected_binding;
        queue_dispatch_t expected_dispatch;
        assign chosen = {tx_id_t'(lane), selection[lane].traffic_class};
        assign pop_old = rst_n && selection[lane].present && head[chosen].present;
        assign expected_binding = '{1'b1, chosen, head[chosen].desc, head[chosen].metadata};
        assign expected_dispatch = '{1'b1, chosen, head[chosen].desc};

        always @(posedge clk) begin
            a_old_head_pop: assert (dispatched[lane].present == pop_old && binding[lane].present == pop_old);
            a_slot_route: assert (dut.scheduler.binding[lane] == binding[lane]);
            a_accept_route: assert (dut.scheduler.tx_accept[lane] == tx_accept[lane]);
            if (pop_old) begin
                a_binding_route: assert (binding[lane] == expected_binding);
                a_dispatch_route: assert (dispatched[lane] == expected_dispatch);
            end
            if (!running || !rst_n)
                a_idle: assert (!dispatched[lane].present && !controls[lane][0].write && !controls[lane][1].write);
        end
    end
endmodule
