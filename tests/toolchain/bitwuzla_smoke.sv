module bitwuzla_smoke (
    input logic clk,
    input logic [7:0] left, right
);
    logic [8:0] sum;
    assign sum = {1'b0, left} + {1'b0, right};

    always @(posedge clk) begin
`ifdef WRONG_BOUND
        a_wrong_bound: assert (sum <= 9'd509);
`else
        a_sum_bound: assert (sum <= 9'd510);
`endif
    end
endmodule
