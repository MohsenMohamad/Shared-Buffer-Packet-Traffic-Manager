// Normalize physical slot controls at the binding boundary, independently
// of the DUT arbiter and presentation enables.
module memory_tx_properties #(
    parameter int PORTS = 4,
    parameter int LATENCY = 1,
    parameter int OFFER_WIDTH = 115,
    localparam int PORT_WIDTH = $clog2(PORTS)
) (
    input logic clk, reset_n, running, initialized,
    input logic [PORT_WIDTH-1:0] cursor,
    input logic [PORTS-1:0] requester, issue_lane, capture_lane,
    input logic [PORTS-1:0][2:0] free_count, outstanding_count, buffered_count,
    input logic [PORTS-1:0][5:0] free_slots, outstanding_slots, buffered_slots,
    input logic [PORTS-1:0] eligible, valid, ready, cell_final, frame_final,
    input logic [PORTS-1:0] cell_return, desc_return,
    input logic [PORTS-1:0][OFFER_WIDTH-1:0] offer,
    input logic issue, capture,
    input logic [PORT_WIDTH-1:0] issue_port, capture_port,
    input logic [2:0] issue_slot, capture_slot
);
    logic [LATENCY-1:0] live;
    logic [LATENCY-1:0][PORT_WIDTH-1:0] route_port;
    logic [LATENCY-1:0][2:0] route_slot;
    logic [PORTS-1:0] winner;

    always_comb begin
        winner = '0;
        for (int offset = 0; offset < PORTS; offset++) begin
            if (requester[(int'(cursor) + offset) % PORTS] && winner == '0)
                winner[(int'(cursor) + offset) % PORTS] = 1;
        end
    end

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            live <= '0;
            route_port <= '0;
            route_slot <= '0;
        end else begin
            live[0] <= issue;
            route_port[0] <= issue_port;
            route_slot[0] <= issue_slot;
            for (int index = 1; index < LATENCY; index++) begin
                live[index] <= live[index-1];
                route_port[index] <= route_port[index-1];
                route_slot[index] <= route_slot[index-1];
            end
        end
    end

    issue_unique: assert property (@(posedge clk) $onehot0(issue_lane));
    capture_unique: assert property (@(posedge clk) $onehot0(capture_lane));
    reset_suppresses: assert property (@(posedge clk)
        !reset_n |-> !issue && !capture && valid == '0 && cell_return == '0 &&
                     desc_return == '0);
    reset_cursor: assert property (@(posedge clk) !reset_n |=> cursor == '0);
    choose_winner: assert property (@(posedge clk) disable iff (!reset_n)
        issue_lane == winner && issue == (|winner) &&
        (!issue || (issue_slot < 6 && issue_lane[issue_port] &&
                    free_slots[issue_port][issue_slot])));
    cursor_gap: assert property (@(posedge clk) disable iff (!reset_n)
        !issue |=> $stable(cursor));
    cursor_advance: assert property (@(posedge clk) disable iff (!reset_n)
        issue |=> int'(cursor) == (int'($past(issue_port)) + 1) % PORTS);
    due_capture: assert property (@(posedge clk) disable iff (!reset_n)
        capture == live[LATENCY-1] &&
        (capture ? capture_port == route_port[LATENCY-1] &&
                   capture_slot == route_slot[LATENCY-1] && capture_slot < 6 &&
                   capture_lane[capture_port] &&
                   outstanding_slots[capture_port][capture_slot] : capture_lane == '0));

    for (genvar port_id = 0; port_id < PORTS; port_id++) begin : lane
        int unsigned wait_edges;
        always_ff @(posedge clk or negedge reset_n) begin
            if (!reset_n) wait_edges <= 0;
            else if (!requester[port_id] || issue_lane[port_id]) wait_edges <= 0;
            else wait_edges <= wait_edges + 1;
        end
        bounded_service: assert property (@(posedge clk) disable iff (!reset_n)
            requester[port_id] && wait_edges == PORTS-1 |-> issue_lane[port_id]);
        slot_partition: assert property (@(posedge clk) disable iff (!reset_n)
            initialized |-> int'(free_count[port_id]) + int'(outstanding_count[port_id]) +
                            int'(buffered_count[port_id]) == 6 &&
                            $countones(free_slots[port_id]) == int'(free_count[port_id]) &&
                            $countones(outstanding_slots[port_id]) ==
                                int'(outstanding_count[port_id]) &&
                            $countones(buffered_slots[port_id]) == int'(buffered_count[port_id]) &&
                            (free_slots[port_id] | outstanding_slots[port_id] |
                             buffered_slots[port_id]) == 6'b111111);
        slot_deltas: assert property (@(posedge clk) disable iff (!reset_n)
            initialized |=> int'(free_count[port_id]) == int'($past(free_count[port_id])) -
                                int'($past(issue_lane[port_id])) +
                                int'($past(cell_return[port_id])) &&
                            int'(outstanding_count[port_id]) ==
                                int'($past(outstanding_count[port_id])) +
                                int'($past(issue_lane[port_id])) -
                                int'($past(capture_lane[port_id])) &&
                            int'(buffered_count[port_id]) ==
                                int'($past(buffered_count[port_id])) +
                                int'($past(capture_lane[port_id])) -
                                int'($past(cell_return[port_id])));
        first_eligible: assert property (@(posedge clk) disable iff (!reset_n)
            eligible[port_id] |-> valid[port_id]);
        only_eligible: assert property (@(posedge clk) disable iff (!reset_n)
            valid[port_id] |-> eligible[port_id] && initialized && running);
        held_offer: assert property (@(posedge clk) disable iff (!reset_n)
            valid[port_id] && !ready[port_id] |=> valid[port_id] && $stable(offer[port_id]));
        exact_returns: assert property (@(posedge clk) disable iff (!reset_n)
            cell_return[port_id] == (valid[port_id] && ready[port_id] && cell_final[port_id]) &&
            desc_return[port_id] == (valid[port_id] && ready[port_id] && frame_final[port_id]));
        stalled_final: cover property (@(posedge clk) disable iff (!reset_n)
            eligible[port_id] && cell_final[port_id] && !ready[port_id] ##1
            cell_return[port_id]);
        full_exchange: cover property (@(posedge clk) disable iff (!reset_n)
            initialized && free_count[port_id] == 0 && capture_lane[port_id] &&
            cell_return[port_id] && issue && !issue_lane[port_id]);
    end
endmodule
