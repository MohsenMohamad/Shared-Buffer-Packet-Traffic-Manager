module tm_scheduler_assertions #(
    parameter int N_TX = 4,
    parameter int N_Q = 16,
    parameter int N_CLASS = 4,
    parameter int MAX_FRAME_BYTES = 1536,
    parameter type qid_t = logic,
    parameter type head_t = logic,
    parameter type binding_t = logic,
    parameter type dispatch_t = logic,
    parameter type deficit_t = logic,
    parameter type beat_count_t = logic
) (
    input logic clk, rst_n, running, run_enable,
    input tm_scheduler_pkg::queue_schedule_t [N_Q-1:0] queue_config,
    input tm_scheduler_pkg::port_schedule_t [N_TX-1:0] port_config,
    input tm_scheduler_pkg::tx_accept_t [N_TX-1:0] tx_accept,
    input head_t [N_Q-1:0] head,
    input binding_t [N_TX-1:0] binding, active_owner, next_owner,
    input dispatch_t [N_TX-1:0] dispatched,
    input logic [N_TX-1:0] bind_window,
    input deficit_t [N_Q-1:0] deficit,
    input tm_scheduler_pkg::balance_t [N_Q-1:0] queue_balance,
    input tm_scheduler_pkg::balance_t [N_TX-1:0] port_balance,
    input tm_scheduler_pkg::slot_control_t [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] slot_control,
    input binding_t [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] slot_capture,
    input beat_count_t [N_TX-1:0] remaining
);
    import tm_multi_fixed::*;
    import tm_scheduler_pkg::*;

    localparam int MAX_DEFICIT = MAX_QUANTUM + MAX_FRAME_BYTES - 1;
    default clocking sample @(posedge clk); endclocking
    default disable iff (!rst_n);

    function automatic balance_t bucket_step(
        input bucket_config_t cfg,
        input balance_t old_balance,
        input frame_length_t cost
    );
        logic [32:0] capacity, available;
        capacity = {1'b0, cfg.capacity, 16'b0};
        available = 33'(old_balance) + 33'(cfg.rate) - {1'b0, cost, 16'b0};
        if (!cfg.enabled)
            return old_balance;
        return available > capacity ? balance_t'(capacity) : balance_t'(available);
    endfunction

    function automatic logic valid_bucket(bucket_config_t cfg);
        return !cfg.enabled || (cfg.capacity >= 16'(MAX_FRAME_BYTES) &&
            cfg.rate != '0 && cfg.rate <= 20'(MAX_RATE));
    endfunction

    for (genvar q = 0; q < N_Q; q++) begin : g_queue
        localparam int E = q / N_CLASS;
        frame_length_t charged;
        assign charged = dispatched[E].present && dispatched[E].qid == qid_t'(q) ?
            binding[E].metadata.length : 16'd0;

        scheduler_deficit_bound: assert property (deficit[q] <= deficit_t'(MAX_DEFICIT));
        scheduler_legal_quantum: assert property (running |->
            (queue_config[q].quantum inside {[quantum_t'(MIN_QUANTUM):quantum_t'(MAX_QUANTUM)]}));
        scheduler_legal_queue_bucket: assert property (running |-> valid_bucket(queue_config[q].bucket));
        scheduler_queue_token_bound: assert property (running && queue_config[q].bucket.enabled |->
            queue_balance[q] <= {queue_config[q].bucket.capacity, 16'b0});
        scheduler_queue_single_debit: assert property (running && queue_config[q].bucket.enabled |=>
            queue_balance[q] == $past(bucket_step(queue_config[q].bucket, queue_balance[q], charged)));
    end

    for (genvar e = 0; e < N_TX; e++) begin : g_egress
        qid_t high_qid;
        logic high_eligible;
        logic [FRAME_SLOTS-1:0] writes;
        frame_length_t charged;
        assign high_qid = qid_t'(e*N_CLASS) | qid_t'(port_config[e].strict_class);
        assign high_eligible = head[high_qid].present &&
            (!queue_config[high_qid].bucket.enabled ||
             head[high_qid].metadata.length <= queue_balance[high_qid][31:16]) &&
            (!port_config[e].bucket.enabled ||
             head[high_qid].metadata.length <= port_balance[e][31:16]);
        assign charged = dispatched[e].present ? binding[e].metadata.length : 16'd0;

        scheduler_legal_beat: assert property (tx_accept[e].beat |-> running && active_owner[e].present);
        scheduler_legal_frame_final: assert property (tx_accept[e].beat |->
            tx_accept[e].frame_final == (remaining[e] == beat_count_t'(1)));
        scheduler_idle_run_disable: assert property (running && !run_enable |-> !active_owner[e].present);
        scheduler_one_binding: assert property ($onehot0(writes) && ((|writes) == binding[e].present));
        scheduler_old_head: assert property (binding[e].present |->
            head[binding[e].qid].present && head[binding[e].qid].desc == binding[e].desc &&
            head[binding[e].qid].metadata == binding[e].metadata &&
            dispatched[e].present && dispatched[e].qid == binding[e].qid &&
            dispatched[e].desc == binding[e].desc);
        scheduler_binding_window: assert property (binding[e].present |-> bind_window[e] && !next_owner[e].present);
        scheduler_strict_precedence: assert property (
            bind_window[e] && port_config[e].mode == STRICT_DRR && high_eligible |->
            binding[e].present && binding[e].qid == high_qid);
        scheduler_successor_stability: assert property (
            next_owner[e].present && !(tx_accept[e].beat && tx_accept[e].frame_final) |=>
            next_owner[e] == $past(next_owner[e]));
        scheduler_legal_port_bucket: assert property (running |-> valid_bucket(port_config[e].bucket));
        scheduler_port_token_bound: assert property (running && port_config[e].bucket.enabled |->
            port_balance[e] <= {port_config[e].bucket.capacity, 16'b0});
        scheduler_port_single_debit: assert property (running && port_config[e].bucket.enabled |=>
            port_balance[e] == $past(bucket_step(port_config[e].bucket, port_balance[e], charged)));

        for (genvar slot = 0; slot < FRAME_SLOTS; slot++) begin : g_write
            assign writes[slot] = slot_control[e][slot].write;
            scheduler_slot_capture: assert property (writes[slot] |->
                slot_control[e][slot].destination == slot_index_t'(slot) &&
                slot_capture[e][slot] == binding[e]);
        end
    end
endmodule

bind tm_scheduler tm_scheduler_assertions #(
    .N_TX(N_TX), .N_Q(N_Q), .N_CLASS(N_CLASS), .MAX_FRAME_BYTES(MAX_FRAME_BYTES),
    .qid_t(qid_t), .head_t(queue_head_t), .binding_t(queue_binding_t),
    .dispatch_t(queue_dispatch_t), .deficit_t(deficit_t), .beat_count_t(beat_count_t)
) scheduler_contract (
    .clk, .rst_n, .running, .run_enable, .queue_config, .port_config, .tx_accept,
    .head, .binding, .active_owner, .next_owner, .dispatched, .bind_window,
    .deficit, .queue_balance, .port_balance, .slot_control, .slot_capture, .remaining
);
