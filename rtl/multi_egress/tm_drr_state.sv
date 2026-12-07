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

    logic park_only;
    logic [N_CLASS-1:0] visit_events, quantum_events, debit_events, empty_events;
    assign park_only = window && !dispatch && !attempt && mode != PACKET_RR &&
        (mode != STRICT_DRR || cursor != strict_class) && visit_open[cursor] && !eligible[cursor];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cursor <= '0;
        else if (dispatch && mode == PACKET_RR)
            cursor <= dispatched_class + class_id_t'(1);
        else if (attempt)
            cursor <= dispatch && !drained ? examined : examined + class_id_t'(1);
        else if (park_only)
            cursor <= cursor + class_id_t'(1);
    end

    for (genvar cls = 0; cls < N_CLASS; cls++) begin : g_class
        localparam class_id_t CLASS = class_id_t'(cls);
        typedef logic [$bits(deficit_t):0] credit_t;
        credit_t credit;

        assign visit_events[cls] = attempt && examined == CLASS;
        assign quantum_events[cls] = visit_events[cls] && !visit_open[cls];
        assign debit_events[cls] = visit_events[cls] && dispatch;
        assign empty_events[cls] = drained && dispatched_class == CLASS;
        assign credit = credit_t'(deficit[cls]) +
            (visit_open[cls] ? credit_t'(0) : credit_t'(quantum[cls]));
        assign fits_deficit[cls] = 16'(credit) >= head_length[cls];

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                visit_open[cls] <= 1'b0;
                deficit[cls] <= '0;
            end else if (empty_events[cls]) begin
                visit_open[cls] <= 1'b0;
                deficit[cls] <= '0;
            end else if (visit_events[cls]) begin
                visit_open[cls] <= debit_events[cls];
                deficit[cls] <= (quantum_events[cls] ? deficit_t'(credit) : deficit[cls]) -
                    (debit_events[cls] ? deficit_t'(head_length[cls]) : deficit_t'(0));
            end
        end
    end
endmodule
