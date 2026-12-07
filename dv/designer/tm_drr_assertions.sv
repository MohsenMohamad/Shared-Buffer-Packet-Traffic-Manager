module tm_drr_assertions #(
    parameter int N_CLASS = 4,
    parameter type deficit_t = logic [12:0]
) (
    input logic clk, rst_n,
    input logic [N_CLASS-1:0] visit, add_quantum, debit, empty_after_pop, visit_open,
    input deficit_t [N_CLASS-1:0] deficit,
    input tm_scheduler_pkg::quantum_t [N_CLASS-1:0] quantum,
    input tm_scheduler_pkg::frame_length_t [N_CLASS-1:0] length
);
    for (genvar cls = 0; cls < N_CLASS; cls++) begin : g_class
        scheduler_single_quantum: assert property (@(posedge clk) disable iff (!rst_n)
            visit[cls] |-> add_quantum[cls] == !visit_open[cls]);

        scheduler_visit_balance: assert property (@(posedge clk) disable iff (!rst_n)
            visit[cls] && !empty_after_pop[cls] |=>
            deficit[cls] == $past(deficit[cls] +
                (add_quantum[cls] ? deficit_t'(quantum[cls]) : deficit_t'(0)) -
                (debit[cls] ? deficit_t'(length[cls]) : deficit_t'(0))));

        scheduler_empty_credit: assert property (@(posedge clk) disable iff (!rst_n)
            empty_after_pop[cls] |=> !visit_open[cls] && deficit[cls] == '0);
    end
endmodule

bind tm_drr_state tm_drr_assertions #(.N_CLASS(N_CLASS), .deficit_t(deficit_t)) visit_contract (
    .clk, .rst_n, .visit(visit_events), .add_quantum(quantum_events), .debit(debit_events),
    .empty_after_pop(empty_events), .visit_open, .deficit, .quantum, .length(head_length)
);
