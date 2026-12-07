module tm_class_select #(
    parameter int N_CLASS = tm_multi_fixed::CLASS_COUNT,
    parameter type class_id_t = logic [1:0]
) (
    input logic window,
    input tm_multi_fixed::schedule_mode_t mode,
    input class_id_t strict_class, cursor,
    input logic [N_CLASS-1:0] eligible, fits_deficit,
    output tm_queue_pkg::selection_t select_head,
    output logic drr_attempt,
    output class_id_t examined
);
    import tm_multi_fixed::*;

    logic [N_CLASS-1:0] group_eligible;
    logic strict_wins;
    logic found;
    class_id_t candidate;

    always_comb begin
        group_eligible = eligible;
        if (mode == STRICT_DRR)
            group_eligible[strict_class] = 1'b0;
    end

    // Cursor already names the current visit when it can continue.
    always_comb begin
        found = 1'b0;
        examined = cursor;
        for (int offset = 0; offset < N_CLASS; offset++) begin
            candidate = cursor + class_id_t'(offset);
            if (!found && group_eligible[candidate]) begin
                examined = candidate;
                found = 1'b1;
            end
        end
    end

    assign strict_wins = mode == STRICT_DRR && eligible[strict_class];
    assign drr_attempt = window && !strict_wins && found && mode != PACKET_RR;
    assign select_head.traffic_class = strict_wins ? strict_class : examined;
    assign select_head.present = window &&
        (strict_wins || (found && (mode == PACKET_RR || fits_deficit[examined])));
endmodule
