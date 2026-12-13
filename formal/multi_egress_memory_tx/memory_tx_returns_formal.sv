// The boundary consumes independently generated, accepted beat events.
// Distinct physical lanes and their payloads remain symbolic.
module memory_tx_returns_formal #(
    parameter int PROFILE = 1,
    parameter int MEM_RD_LATENCY = 1,
    localparam int PORTS = PROFILE == 1 ? 2 : 4,
    localparam type cell_id_t = logic [(PROFILE == 1 ? 4 : 10)-1:0],
    localparam type qid_t = logic [(PROFILE == 1 ? 3 : 4)-1:0],
    localparam type desc_id_t = logic [(PROFILE == 1 ? 3 : 8)-1:0]
)(
    input logic clk,
    input logic [PORTS-1:0] valid, ready, last, cell_boundary,
    input cell_id_t [PORTS-1:0] cell_address,
    input qid_t [PORTS-1:0] qid,
    input desc_id_t [PORTS-1:0] desc
);
    tm_scheduler_pkg::tx_accept_t [PORTS-1:0] accept;
    logic [PORTS-1:0] accept_cell, tx_present, tx_final;
    cell_id_t [PORTS-1:0] tx_cell;
    qid_t [PORTS-1:0] tx_qid;
    desc_id_t [PORTS-1:0] tx_desc;

    assign accept_cell = valid & ready & (last | cell_boundary);
    tm_tx_returns #(.N_TX(PORTS), .cell_id_t(cell_id_t), .qid_t(qid_t), .desc_id_t(desc_id_t)) dut (
        .accepted_cell_final(accept_cell), .accept, .cell_address, .qid, .desc,
        .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc
    );

    for (genvar lane = 0; lane < PORTS; lane++) begin : g_lane
        assign accept[lane] = '{valid[lane] && ready[lane],
                                valid[lane] && ready[lane] && last[lane]};
        always @(posedge clk) begin
            a_return: assert (tx_present[lane] == accept_cell[lane] &&
                tx_final[lane] == (valid[lane] && ready[lane] && last[lane]) &&
                (!tx_present[lane] || {tx_cell[lane],tx_qid[lane],tx_desc[lane]} ==
                                      {cell_address[lane],qid[lane],desc[lane]}));
            c_stall: cover (valid[lane] && last[lane] && !ready[lane] && !tx_present[lane]);
        end
    end
    always @(posedge clk) c_parallel: cover (&tx_present);
endmodule
