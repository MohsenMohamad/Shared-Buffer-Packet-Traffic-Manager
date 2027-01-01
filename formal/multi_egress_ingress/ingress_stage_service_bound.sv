// Conditional closed-cell bound. The production caller supplies the
// arrival, removal and accepted-service premises through separate proofs.
module ingress_stage_service_bound #(
    parameter int PROFILE = tm_multi_fixed::PRIMARY,
    parameter int MEM_RD_LATENCY = 1
)(
    input logic clk, rst_n, closes, takes, partial,
    input logic [2:0] invalidated
);
    localparam int LANES = (PROFILE == tm_multi_fixed::SMALL) ? 2 : 4;
    logic history = 0;
    logic [6:0] previous_closures;
    logic [2:0] closed;
    logic [$clog2(LANES)-1:0] wait_age;
    wire [3:0] after_take = 4'(closed) - 4'(takes);
    wire [3:0] next_closed = after_take - 4'(invalidated) + 4'(closes);

    always @(posedge clk) begin
        history <= 1;
        if (!history)
            assume (!rst_n);
        if (history && rst_n) begin
            assume ($countones({previous_closures, closes}) <= 2);
            assume (!takes || closed != 0);
            assume (4'(invalidated) <= after_take);
            assume (closed == 0 || int'(wait_age) != LANES - 1 || takes);
            // A closure clears the lane's word index before the next edge.
            assume (!previous_closures[0] || !partial);
            a_closed_bound: assert (closed <= 2);
            a_closed_next_bound: assert (next_closed <= 2);
            c_two_closed: cover (closed == 2);
            if (LANES == 2) begin
                a_small_total_bound: assert (4'(closed) + 4'(partial) <= 2);
                a_small_after_write_at_most_one: assert (after_take <= 1);
                c_small_partial_and_closed: cover (closed == 1 && partial);
            end else begin
                c_primary_partial_and_two_closed: cover (closed == 2 && partial);
            end
        end
    end

    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            previous_closures <= 0;
            closed <= 0;
            wait_age <= 0;
        end else begin
            previous_closures <= {previous_closures[5:0], closes};
            closed <= 3'(next_closed);
            if (closed == 0 || takes)
                wait_age <= 0;
            else
                wait_age <= wait_age + 1'b1;
        end
endmodule
