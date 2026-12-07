module tm_token_bucket (
    input logic clk, rst_n, running, start,
    input tm_scheduler_pkg::bucket_config_t config_value,
    input logic charge,
    input tm_scheduler_pkg::frame_length_t length,
    output tm_scheduler_pkg::balance_t balance
);
    import tm_multi_fixed::RATE_FRACTION_BITS;
    import tm_scheduler_pkg::balance_t;
    typedef logic [$bits(balance_t):0] wide_balance_t;

    balance_t capacity;
    wide_balance_t after_refill;
    logic debit;

    assign capacity = {config_value.capacity, {RATE_FRACTION_BITS{1'b0}}};
    assign debit = charge && config_value.enabled;
    assign after_refill = wide_balance_t'(balance) -
        (debit ? {1'b0, length, {RATE_FRACTION_BITS{1'b0}}} : wide_balance_t'(0)) +
        wide_balance_t'(config_value.rate);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            balance <= '0;
        else if (start)
            balance <= config_value.enabled ? capacity : '0;
        else if (running && config_value.enabled)
            balance <= after_refill >= wide_balance_t'(capacity) ? capacity : balance_t'(after_refill);
    end
endmodule
