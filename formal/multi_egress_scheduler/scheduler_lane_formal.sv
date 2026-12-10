module scheduler_lane_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
    , parameter int FOCUS_LANE = 0
) (
    input logic clk, rst_n, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [1:0][N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [1:0][N_TX-1:0] port_config,
    input queue_head_t [1:0][N_Q-1:0] head,
    input desc_count_t [1:0][N_Q-1:0] depth,
    input logic [1:0][N_TX-1:0] sink,
    input logic [1:0] append_present,
    input qid_t [1:0] append_qid
);
    import tm_scheduler_pkg::*;
    localparam int FIRST = FOCUS_LANE * N_CLASS;

    typedef struct packed {
        logic running, window, current, park;
        tm_queue_pkg::selection_t selection;
        queue_binding_t binding;
        class_id_t cursor;
        logic [N_CLASS-1:0] open_visits;
        deficit_t [N_CLASS-1:0] deficit;
        balance_t [N_CLASS-1:0] queue_balance;
        balance_t port_balance;
        slot_control_t [FRAME_SLOTS-1:0] controls;
        queue_binding_t [FRAME_SLOTS-1:0] capture, slots;
        beat_count_t [FRAME_SLOTS-1:0] bank_beats;
        slot_index_t active_index;
        queue_binding_t active_owner, next_owner;
        beat_count_t remaining;
    } lane_view_t;
    lane_view_t [1:0] view;
    logic sampled = 1'b0;
    logic [1:0] append_here;

    for (genvar variant = 0; variant < 2; variant++) begin : g_variant
        assign append_here[variant] = append_present[variant] &&
            int'(append_qid[variant]) / N_CLASS == FOCUS_LANE;
        queue_schedule_t [N_Q-1:0] queues;
        port_schedule_t [N_TX-1:0] ports;
        queue_head_t [N_Q-1:0] heads;
        desc_count_t [N_Q-1:0] depths;
        logic [N_Q-1:0] active, open_visits;
        deficit_t [N_Q-1:0] deficit;
        balance_t [N_Q-1:0] queue_balance;
        balance_t [N_TX-1:0] port_balance;
        logic running;
        logic [N_TX-1:0] window;
        tx_accept_t [N_TX-1:0] accept;
        tm_queue_pkg::selection_t [N_TX-1:0] selection;
        queue_binding_t [N_TX-1:0] binding, active_owner, next_owner;
        slot_control_t [N_TX-1:0][FRAME_SLOTS-1:0] controls;
        queue_binding_t [N_TX-1:0][FRAME_SLOTS-1:0] capture, slots;
        slot_index_t [N_TX-1:0] active_index;
        beat_count_t [N_TX-1:0] remaining;
        class_id_t [N_TX-1:0] cursor;

        for (genvar qid = 0; qid < N_Q; qid++) begin : g_queue
            localparam int SOURCE = qid / N_CLASS == FOCUS_LANE ? 0 : variant;
            assign queues[qid] = queue_config[SOURCE][qid];
            assign heads[qid] = head[SOURCE][qid];
            assign depths[qid] = depth[SOURCE][qid];
            assign active[qid] = heads[qid].present;
        end

        for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
            localparam int SOURCE = lane == FOCUS_LANE ? 0 : variant;
            wire qid_t qid = {tx_id_t'(lane), selection[lane].traffic_class};
            assign ports[lane] = port_config[SOURCE][lane];
            assign binding[lane] = '{selection[lane].present && heads[qid].present,
                                     qid, heads[qid].desc, heads[qid].metadata};
            assign accept[lane].beat = rst_n && running && active_owner[lane].present && sink[SOURCE][lane];
            assign accept[lane].frame_final = accept[lane].beat && remaining[lane] == 1;
        end

        tm_scheduler_core #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
            .clk, .rst_n, .run_enable, .queue_config(queues), .port_config(ports), .tx_accept(accept),
            .append_present(append_present[variant]), .append_qid(append_qid[variant]),
            .head(heads), .active, .depth(depths), .binding, .select_head(selection),
            .running, .bind_window(window), .cursor, .visit_open(open_visits), .deficit,
            .queue_balance, .port_balance, .slot_control(controls), .slot_capture(capture), .slots,
            .active_index, .active_owner, .next_owner, .remaining
        );

        assign view[variant] = '{
            running, window[FOCUS_LANE],
            dut.g_egress[FOCUS_LANE].visits.current_valid, dut.g_egress[FOCUS_LANE].visits.new_park,
            selection[FOCUS_LANE], binding[FOCUS_LANE], cursor[FOCUS_LANE],
            open_visits[FIRST+:N_CLASS], deficit[FIRST+:N_CLASS],
            queue_balance[FIRST+:N_CLASS], port_balance[FOCUS_LANE], controls[FOCUS_LANE],
            capture[FOCUS_LANE], slots[FOCUS_LANE], dut.g_egress[FOCUS_LANE].frames.beats,
            active_index[FOCUS_LANE], active_owner[FOCUS_LANE], next_owner[FOCUS_LANE],
            remaining[FOCUS_LANE]
        };
    end

    always @(posedge clk) begin
        sampled <= 1'b1;
        if (!sampled) assume (!rst_n);
        // Publication is scalar. The focused lane sees the same local
        // publication whether the other copy is quiet or publishes elsewhere.
        assume (append_here[0] == append_here[1]);
        if (append_here[0]) assume (append_qid[0] == append_qid[1]);
        if (sampled && rst_n) a_lane_isolation: assert (view[0] == view[1]);
    end
endmodule
