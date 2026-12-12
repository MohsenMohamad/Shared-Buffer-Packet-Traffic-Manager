// Requesters are independent symbolic caller inputs. Ready does not enter
// this arbitration boundary.
module memory_tx_arbiter_formal #(
    parameter int PROFILE = 0,
    parameter int MEM_RD_LATENCY = 1,
    localparam int PORTS = PROFILE == 0 ? 4 : 2,
    localparam type port_t = logic [$clog2(PORTS)-1:0]
)(
    input logic clk, rst_n, running,
    input logic [PORTS-1:0] requester
);
    port_t expected_cursor;
    logic sampled = 0;
    logic [PORTS-1:0] request, grant, expected;
    logic [PORTS-1:0][$clog2(PORTS):0] wait_count;

    assign request = rst_n && running ? requester : '0;
    tm_read_arbiter #(.N_TX(PORTS), .tx_id_t(port_t)) dut (.clk, .rst_n, .eligible(request), .grant);

    always_comb begin
        expected = '0;
        for (int index = 0; index < PORTS; index++)
            if (expected == '0) expected[(int'(expected_cursor)+index)%PORTS] =
                request[(int'(expected_cursor)+index)%PORTS];
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            expected_cursor <= '0;
            wait_count <= '0;
        end else begin
            for (int lane = 0; lane < PORTS; lane++) begin
                if (expected[lane]) expected_cursor <= port_t'(lane+1);
                if (!request[lane] || expected[lane]) wait_count[lane] <= 0;
                else wait_count[lane] <= wait_count[lane] + 1'b1;
            end
        end
    end

    always @(posedge clk) begin
        sampled <= 1;
        if (!sampled) assume (!rst_n);
        else begin
            a_winner: assert (grant == expected && $onehot0(grant));
            a_cursor: assert (dut.cursor == expected_cursor);
            c_all_request: cover (&request);
            c_rotation: cover ((&request) && grant[PORTS-1] && $past(grant[PORTS-2]));
            c_gap_hold: cover (rst_n && !running && expected_cursor != 0);
        end
    end

    for (genvar lane = 0; lane < PORTS; lane++) begin : g_bound
        always @(posedge clk) if (sampled)
            a_bound: assert (!request[lane] || int'(wait_count[lane]) < PORTS);
    end
endmodule
