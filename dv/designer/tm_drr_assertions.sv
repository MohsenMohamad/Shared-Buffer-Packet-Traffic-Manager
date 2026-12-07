module tm_drr_assertions #(
    parameter int N_CLASS = 4,
    parameter type class_id_t = logic [1:0],
    parameter type deficit_t = logic [12:0]
) (
    input logic clk, rst_n, window, current_valid, new_park, attempt, dispatch, drained,
    input tm_multi_fixed::schedule_mode_t mode,
    input class_id_t cursor, strict_class, examined, dispatched_class,
    input logic [N_CLASS-1:0] eligible,
    input logic [N_CLASS-1:0] visit, add_quantum, debit, empty_after_pop, visit_open,
    input deficit_t [N_CLASS-1:0] deficit,
    input tm_scheduler_pkg::quantum_t [N_CLASS-1:0] quantum,
    input tm_scheduler_pkg::frame_length_t [N_CLASS-1:0] length
);
    import tm_multi_fixed::*;

    logic [N_CLASS-1:0] current, group_eligible;
    logic strict_service, drr_window;
    default clocking sample @(posedge clk); endclocking
    default disable iff (!rst_n);

    assign strict_service = mode == STRICT_DRR && eligible[strict_class];
    assign drr_window = window && mode != PACKET_RR && !strict_service;
    always_comb begin
        group_eligible = eligible;
        if (mode == STRICT_DRR)
            group_eligible[strict_class] = 1'b0;
    end

    scheduler_current_open: assert property (current_valid |-> visit_open[cursor]);
    scheduler_single_current: assert property ($onehot0(current));
    scheduler_park_cause: assert property (
        new_park == (drr_window && current[cursor] && !eligible[cursor]));
    scheduler_parked_cannot_repark: assert property (
        visit_open[cursor] && !current[cursor] |-> !new_park);
    scheduler_examines_eligible: assert property (
        (attempt == (drr_window && (|group_eligible))) &&
        (!attempt || group_eligible[examined]));
    scheduler_no_peer_holds: assert property (
        drr_window && !(|group_eligible) && !new_park |=> $stable({cursor, current_valid}));
    scheduler_park_advances_once: assert property (
        new_park && !(|group_eligible) |=>
        !current_valid && cursor == $past(cursor + class_id_t'(1)));
    scheduler_peer_outcome: assert property (
        attempt |=> current_valid == $past(dispatch && !drained) &&
        cursor == $past(dispatch && !drained ? examined : examined + class_id_t'(1)));
    scheduler_park_skips_blocked: assert property (new_park && attempt |-> examined != cursor);
    scheduler_rr_cursor: assert property (window && dispatch && mode == PACKET_RR |=>
        !current_valid && cursor == $past(dispatched_class + class_id_t'(1)));

    // Each instance observes its own window and decisions even when a different
    // egress dispatches on the same edge.
    scheduler_no_window_holds: assert property (
        !window |=> $stable({cursor, current_valid, visit_open, deficit}));
    scheduler_strict_holds: assert property (
        window && strict_service |=> $stable({cursor, current_valid, visit_open, deficit}));

    for (genvar cls = 0; cls < N_CLASS; cls++) begin : g_class
        assign current[cls] = current_valid && visit_open[cls] && cursor == class_id_t'(cls);

        scheduler_commit_controls: assert property (
            (visit[cls] == (attempt && examined == class_id_t'(cls))) &&
            (debit[cls] == (attempt && dispatch && examined == class_id_t'(cls))) &&
            (empty_after_pop[cls] == (drained && dispatched_class == class_id_t'(cls))));
        scheduler_unexamined_stable: assert property (
            !visit[cls] && !empty_after_pop[cls] |=> $stable({visit_open[cls], deficit[cls]}));

        scheduler_single_quantum: assert property (
            visit[cls] |-> add_quantum[cls] == !visit_open[cls]);
        scheduler_no_extra_quantum: assert property (
            visit_open[cls] |-> !add_quantum[cls]);

        scheduler_visit_balance: assert property (
            visit[cls] && !empty_after_pop[cls] |=>
            deficit[cls] == $past(deficit[cls] +
                (add_quantum[cls] ? deficit_t'(quantum[cls]) : deficit_t'(0)) -
                (debit[cls] ? deficit_t'(length[cls]) : deficit_t'(0))));

        scheduler_empty_credit: assert property (
            empty_after_pop[cls] |=> !visit_open[cls] && deficit[cls] == '0);
        scheduler_parked_credit: assert property (
            visit_open[cls] && !current[cls] && !visit[cls] && !empty_after_pop[cls] |=>
            $stable({visit_open[cls], deficit[cls]}));
        scheduler_insufficient_credit: assert property (
            visit[cls] && !debit[cls] |=> !visit_open[cls] &&
            deficit[cls] == $past(deficit[cls] +
                (visit_open[cls] ? deficit_t'(0) : deficit_t'(quantum[cls]))));
    end
endmodule

bind tm_drr_state tm_drr_assertions #(
    .N_CLASS(N_CLASS), .class_id_t(class_id_t), .deficit_t(deficit_t)
) visit_contract (
    .clk, .rst_n, .window, .current_valid, .new_park, .attempt, .dispatch, .drained,
    .mode, .cursor, .strict_class, .examined, .dispatched_class, .eligible,
    .visit(visit_events), .add_quantum(quantum_events), .debit(debit_events),
    .empty_after_pop(empty_events), .visit_open, .deficit, .quantum, .length(head_length)
);
