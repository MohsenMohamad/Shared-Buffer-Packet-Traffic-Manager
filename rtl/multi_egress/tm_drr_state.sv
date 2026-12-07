module tm_drr_state #(
    parameter int N_CLASS = tm_multi_fixed::CLASS_COUNT,
    parameter type class_id_t = logic [1:0],
    parameter type deficit_t = logic [12:0]
) (
    input logic clk, rst_n, window,
    input tm_multi_fixed::schedule_mode_t mode,
    input class_id_t strict_class,
    input logic [N_CLASS-1:0] eligible,
    input tm_scheduler_pkg::quantum_t [N_CLASS-1:0] quantum,
    input tm_scheduler_pkg::frame_length_t [N_CLASS-1:0] head_length,
    input logic attempt,
    input class_id_t examined,
    input logic dispatch, drained,
    input class_id_t dispatched_class,
    output logic [N_CLASS-1:0] fits_deficit,
    output class_id_t cursor,
    output logic [N_CLASS-1:0] visit_open,
    output deficit_t [N_CLASS-1:0] deficit
);
    import tm_multi_fixed::*;

    // An open visit is CURRENT only when current_valid names it through
    // cursor. All other open visits are PARKED. A closed visit may keep credit.
    logic current_valid;
    typedef struct packed {
        class_id_t cursor;
        logic current_valid;
    } visit_position_t;
    visit_position_t next_position;
    logic strict_wins, new_park, retain_examined;
    logic [N_CLASS-1:0] visit_events, quantum_events, debit_events, empty_events;

    assign strict_wins = mode == STRICT_DRR && eligible[strict_class];
    assign new_park = window && mode != PACKET_RR && !strict_wins &&
        current_valid && !eligible[cursor];
    assign retain_examined = dispatch && !drained;

    // The cursor already starts the scan at the current class. A blocked
    // class is skipped by the selector, so a peer's outcome takes precedence.
    always_comb begin
        next_position = '{cursor, current_valid};
        if (window) begin
            if (dispatch && mode == PACKET_RR)
                next_position = '{dispatched_class + class_id_t'(1), 1'b0};
            else if (attempt)
                next_position = '{
                    retain_examined ? examined : examined + class_id_t'(1), retain_examined
                };
            else if (new_park)
                next_position = '{cursor + class_id_t'(1), 1'b0};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            {cursor, current_valid} <= '0;
        else
            {cursor, current_valid} <= next_position;
    end

    for (genvar cls = 0; cls < N_CLASS; cls++) begin : g_class
        localparam class_id_t CLASS = class_id_t'(cls);
        typedef logic [$bits(deficit_t):0] credit_t;
        credit_t credit;
        logic next_open;
        deficit_t next_deficit;

        assign visit_events[cls] = attempt && examined == CLASS;
        assign quantum_events[cls] = visit_events[cls] && !visit_open[cls];
        assign debit_events[cls] = visit_events[cls] && dispatch;
        assign empty_events[cls] = drained && dispatched_class == CLASS;
        assign credit = credit_t'(deficit[cls]) +
            (visit_open[cls] ? credit_t'(0) : credit_t'(quantum[cls]));
        assign fits_deficit[cls] = 16'(credit) >= head_length[cls];

        always_comb begin
            next_open = visit_open[cls];
            next_deficit = deficit[cls];
            if (empty_events[cls]) begin
                next_open = 1'b0;
                next_deficit = '0;
            end else if (visit_events[cls]) begin
                next_open = debit_events[cls];
                next_deficit = (quantum_events[cls] ? deficit_t'(credit) : deficit[cls]) -
                    (debit_events[cls] ? deficit_t'(head_length[cls]) : deficit_t'(0));
            end
        end

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                visit_open[cls] <= 1'b0;
                deficit[cls] <= '0;
            end else begin
                visit_open[cls] <= next_open;
                deficit[cls] <= next_deficit;
            end
        end
    end
endmodule
