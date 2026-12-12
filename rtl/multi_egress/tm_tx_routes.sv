module tm_tx_routes #(
    parameter int LATENCY = 1,
    parameter type tx_id_t = logic
) (
    input logic clk, rst_n,
    input logic issue_enable,
    input tx_id_t issue_egress,
    input tm_memory_tx_pkg::data_slot_t issue_slot,
    output logic due_enable,
    output tx_id_t due_egress,
    output tm_memory_tx_pkg::data_slot_t due_slot
);
    typedef struct packed {
        logic valid;
        tx_id_t egress;
        tm_memory_tx_pkg::data_slot_t slot;
    } route_t;

    route_t [LATENCY-1:0] route;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            route <= '0;
        else begin
            route[0] <= '{valid: issue_enable, egress: issue_egress, slot: issue_slot};
            for (int stage = 1; stage < LATENCY; stage++)
                route[stage] <= route[stage-1];
        end
    end

    assign due_enable = rst_n && route[LATENCY-1].valid;
    assign due_egress = route[LATENCY-1].egress;
    assign due_slot = route[LATENCY-1].slot;
endmodule
