module scheduler_charge_formal #(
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
    input logic [N_TX-1:0] sink,
    input queue_head_t [N_Q-1:0] head,
    input desc_count_t [N_Q-1:0] depth,
    input logic append_present,
    input qid_t append_qid
);
    import tm_scheduler_pkg::*;

    queue_binding_t [N_TX-1:0] binding, active_owner, next_owner;
    tm_queue_pkg::selection_t [N_TX-1:0] select_head;
    tx_accept_t [N_TX-1:0] tx_accept;
    balance_t [N_TX-1:0] port_balance;
    balance_t [N_Q-1:0] queue_balance;
    beat_count_t [N_TX-1:0] remaining;
    logic [N_TX-1:0] bind_window;
    logic [N_Q-1:0] active;
    logic running;
    logic sampled = 1'b0;

    tm_scheduler_core #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .run_enable, .queue_config, .port_config, .tx_accept,
        .append_present, .append_qid, .head, .active, .depth, .binding, .select_head,
        .running, .bind_window, .cursor(), .visit_open(), .deficit(),
        .queue_balance, .port_balance, .slot_control(), .slot_capture(), .slots(), .active_index(),
        .active_owner, .next_owner, .remaining
    );

    always @(posedge clk) begin
        sampled <= 1'b1;
        if (!sampled) assume (!rst_n);
        if (!rst_n) begin
            assert (!running && !dut.start);
        end else if (sampled) begin
            assert (running == ($past(rst_n) && $past(run_enable)));
            assert (dut.start == (run_enable && !running));
        end
    end

    for (genvar qid = 0; qid < N_Q; qid++) begin : g_head
        assign active[qid] = head[qid].present;
        always @(posedge clk) begin
            assume (active[qid] == (depth[qid] != 0));
            assume (depth[qid] <= desc_count_t'(N_DESC));
            if (active[qid]) assume (head[qid].metadata.length inside {[16'd60:16'(MAX_FRAME_BYTES)]});
        end
    end

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        localparam int FIRST = lane * N_CLASS;
        wire [N_CLASS-1:0] eligible = dut.g_egress[lane].eligible;
        qid_t chosen;
        logic window_ok;

        // FP-QUEUE guarantees that a selection returns only the old head
        // for the specified physical lane and class.
        assign chosen = {tx_id_t'(lane), select_head[lane].traffic_class};
        assign binding[lane] = '{select_head[lane].present && head[chosen].present,
                                 chosen, head[chosen].desc, head[chosen].metadata};
        assign tx_accept[lane].beat = rst_n && running && active_owner[lane].present && sink[lane];
        assign tx_accept[lane].frame_final = tx_accept[lane].beat && remaining[lane] == 1;
        assign window_ok = rst_n && running && !next_owner[lane].present &&
                           (!active_owner[lane].present || remaining[lane] <= 16);

        always @(posedge clk) begin
            a_port_start: assert (dut.g_egress[lane].port_bucket.start == dut.start);
            a_port_running: assert (dut.g_egress[lane].port_bucket.running == running);
            a_port_config: assert (dut.g_egress[lane].port_bucket.config_value == port_config[lane].bucket);
            a_slot_window: assert (bind_window[lane] == window_ok);
            a_slot_input: assert (dut.g_egress[lane].frames.binding == binding[lane] &&
                                  dut.g_egress[lane].frames.accept == tx_accept[lane] &&
                                  dut.g_egress[lane].frames.running == running);
            a_visit_input: assert (
                dut.g_egress[lane].visits.window == window_ok &&
                dut.g_egress[lane].visits.mode == port_config[lane].mode &&
                dut.g_egress[lane].visits.strict_class == port_config[lane].strict_class &&
                dut.g_egress[lane].visits.eligible == eligible &&
                dut.g_egress[lane].visits.attempt == dut.g_egress[lane].selection.drr_attempt &&
                dut.g_egress[lane].visits.examined == dut.g_egress[lane].selection.examined &&
                dut.g_egress[lane].visits.dispatch == binding[lane].present &&
                dut.g_egress[lane].visits.dispatched_class == select_head[lane].traffic_class);
            a_selection_input: assert (
                dut.g_egress[lane].selection.window == window_ok &&
                dut.g_egress[lane].selection.mode == port_config[lane].mode &&
                dut.g_egress[lane].selection.strict_class == port_config[lane].strict_class &&
                dut.g_egress[lane].selection.cursor == dut.g_egress[lane].visits.cursor &&
                dut.g_egress[lane].selection.eligible == eligible &&
                dut.g_egress[lane].selection.fits_deficit == dut.g_egress[lane].visits.fits_deficit);
            if (select_head[lane].present) begin
                assert (window_ok && eligible[select_head[lane].traffic_class]);
                assert (binding[lane].present);
            end
            a_port_charge: assert (dut.g_egress[lane].port_bucket.charge == binding[lane].present);
            if (dut.g_egress[lane].port_bucket.charge) begin
                assert (running && dut.g_egress[lane].port_bucket.length == head[chosen].metadata.length);
                if (port_config[lane].bucket.enabled)
                    assert (port_balance[lane] >= {dut.g_egress[lane].port_bucket.length, 16'b0});
            end
            a_merged_empty: assert (dut.g_egress[lane].drained ==
                (binding[lane].present && depth[chosen] == 1 && !(append_present && append_qid == chosen)));
        end

        for (genvar cls = 0; cls < N_CLASS; cls++) begin : g_class
            localparam int Q = FIRST + cls;
            wire charge = dut.g_egress[lane].g_class[cls].queue_bucket.charge;
            wire [15:0] length = dut.g_egress[lane].g_class[cls].queue_bucket.length;
            always @(posedge clk) begin
                a_old_eligibility: assert (eligible[cls] == (head[Q].present &&
                    (!queue_config[Q].bucket.enabled || queue_balance[Q] >= {head[Q].metadata.length, 16'b0}) &&
                    (!port_config[lane].bucket.enabled || port_balance[lane] >= {head[Q].metadata.length, 16'b0})));
                a_queue_start: assert (dut.g_egress[lane].g_class[cls].queue_bucket.start == dut.start);
                a_queue_running: assert (dut.g_egress[lane].g_class[cls].queue_bucket.running == running);
                a_queue_config: assert (dut.g_egress[lane].g_class[cls].queue_bucket.config_value ==
                                         queue_config[Q].bucket);
                a_visit_credit_input: assert (
                    dut.g_egress[lane].visits.quantum[cls] == queue_config[Q].quantum &&
                    dut.g_egress[lane].visits.head_length[cls] == head[Q].metadata.length);
                a_queue_charge: assert (charge == (binding[lane].present && chosen == qid_t'(Q)));
                if (charge) begin
                    assert (running && length == head[Q].metadata.length);
                    if (queue_config[Q].bucket.enabled)
                        assert (queue_balance[Q] >= {length, 16'b0});
                end
            end
        end
    end
endmodule
