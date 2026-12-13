module tm_tx_returns #(
    parameter int N_TX = 4,
    parameter type cell_id_t = logic,
    parameter type qid_t = logic,
    parameter type desc_id_t = logic
) (
    input logic [N_TX-1:0] accepted_cell_final,
    input tm_scheduler_pkg::tx_accept_t [N_TX-1:0] accept,
    input cell_id_t [N_TX-1:0] cell_address,
    input qid_t [N_TX-1:0] qid,
    input desc_id_t [N_TX-1:0] desc,
    output logic [N_TX-1:0] tx_present, tx_final,
    output cell_id_t [N_TX-1:0] tx_cell,
    output qid_t [N_TX-1:0] tx_qid,
    output desc_id_t [N_TX-1:0] tx_desc
);
    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        assign tx_present[lane] = accepted_cell_final[lane];
        assign tx_final[lane] = accept[lane].frame_final;
    end
    assign tx_cell = cell_address;
    assign tx_qid = qid;
    assign tx_desc = desc;
endmodule
