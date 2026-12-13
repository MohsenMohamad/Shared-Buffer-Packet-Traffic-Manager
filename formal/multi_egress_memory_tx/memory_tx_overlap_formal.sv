// Legal scalar writes and publications, three distinct owners per lane per epoch.
module memory_tx_overlap_formal #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
    ,
`define TM_MULTI_ANSI_TYPES
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n,
    input logic [N_TX-1:0] ready
);
    import tm_scheduler_pkg::*;
    localparam int CELLS_PER_LANE = 7;
    localparam int FIRST_PUBLICATION = CELLS_PER_LANE*N_TX + 2;
    localparam int SUCCESSOR_PUBLICATION = FIRST_PUBLICATION + 14;
    localparam int THIRD_PUBLICATION = SUCCESSOR_PUBLICATION + 4*N_TX + 2;
    localparam int STOP = THIRD_PUBLICATION + N_TX;
    logic [1:0] reset_samples = 0;
    logic [$clog2(STOP+1)-1:0] phase;
    queue_schedule_t [N_Q-1:0] queue_config;
    port_schedule_t [N_TX-1:0] port_config;
    queue_publication_t publication;
    queue_binding_t [N_TX-1:0] binding, active_owner, next_owner;
    beat_count_t [N_TX-1:0] remaining;
    tx_accept_t [N_TX-1:0] accept;
    egress_t [N_TX-1:0] egress;
    payload_read_t ram_read;
    payload_write_t write_command, ram_write;
    cell_append_t append_command, link_append;
    cell_lookup_t tx_lookup, abort_lookup;
    cell_id_t cleanup_next;
    cell_payload_t read_data;
    logic running;
    tx_issue_t issue;
    tx_capture_t capture;
    logic [N_TX-1:0] tx_present, tx_final;
    cell_id_t [N_TX-1:0] tx_cell;
    qid_t [N_TX-1:0] tx_qid;
    desc_id_t [N_TX-1:0] tx_desc;

    typedef struct packed {
        logic valid;
        desc_id_t desc;
        cell_id_t address;
    } issued_owner_t;
    issued_owner_t [MEM_RD_LATENCY-1:0] in_flight;
    logic [N_TX-1:0] finished_turnover;

    always @(posedge clk) if (reset_samples < 2) begin
        assume (!rst_n);
        reset_samples <= reset_samples + 1'b1;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= 0;
            in_flight <= '0;
        end else begin
            if (int'(phase) < STOP) phase <= phase + 1'b1;
            in_flight[0] <= '{issue.enable, issue.cell_ref.desc, issue.cell_ref.address};
            for (int index = 1; index < MEM_RD_LATENCY; index++)
                in_flight[index] <= in_flight[index-1];
        end
    end

    always_comb begin
        int offset, lane, role, pos, first_cell, cells, length;
        write_command = '0;
        append_command = '0;
        publication = '0;
        if (rst_n && phase >= 1 && int'(phase) <= CELLS_PER_LANE*N_TX) begin
            offset = int'(phase)-1;
            pos = offset % CELLS_PER_LANE;
            write_command = '{1'b1, cell_id_t'(offset), cell_payload_t'(offset+1)};
            if (pos != 0 && pos != 2 && pos != 5)
                append_command = '{1'b1, cell_id_t'(offset-1), cell_id_t'(offset)};
        end
        for (int rank = 0; rank < 3*N_TX; rank++) begin
            lane = rank % N_TX;
            role = rank / N_TX;
            first_cell = CELLS_PER_LANE*lane + (role == 0 ? 0 : role == 1 ? 2 : 5);
            cells = role == 1 ? 3 : 2;
            length = role == 1 ? 129 : 65;
            if (rst_n && int'(phase) == (role == 0 ? FIRST_PUBLICATION + lane :
                role == 1 ? SUCCESSOR_PUBLICATION + 4*lane : THIRD_PUBLICATION + lane))
                publication = '{1'b1, qid_t'(4*lane), desc_id_t'(rank),
                    '{rx_id_t'(lane), 16'h5a40, cell_id_t'(first_cell), cell_count_t'(cells),
                      16'(length), 2'(role), role == 2}};
        end
    end

    for (genvar qid = 0; qid < N_Q; qid++) begin : g_queue_policy
        assign queue_config[qid] = '{quantum_t'(MAX_FRAME_BYTES), '0};
    end
    for (genvar lane = 0; lane < N_TX; lane++) begin : g_config
        assign port_config[lane] = '{tm_multi_fixed::PACKET_RR, '0, '0};
    end

    tm_memory_tx_system #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .initialized(rst_n), .run_enable(rst_n), .queue_config, .port_config,
        .publication, .egress_ready(ready), .egress,
        .committed_write(write_command), .committed_append(append_command),
        .cleanup_lookup('0), .cleanup_next, .ram_read, .ram_write, .ram_data(read_data),
        .running, .binding, .active_owner, .next_owner, .remaining, .accept,
        .issue, .capture, .link_append, .tx_lookup, .abort_lookup, .tx_present, .tx_final,
        .tx_cell, .tx_qid, .tx_desc
    );
    tm_payload_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) store (
        .clk, .read_command(ram_read), .write_command(ram_write), .read_data
    );

    always @(posedge clk) if (reset_samples == 2) begin
        a_route_presence: assert (capture.enable == (rst_n && in_flight[MEM_RD_LATENCY-1].valid));
        a_capture_image: assert (!capture.enable || capture.data[$bits(cell_id_t)-1:0] ==
            in_flight[MEM_RD_LATENCY-1].address + cell_id_t'(1));
        c_exchange: cover (rst_n && issue.enable && capture.enable && (|tx_present));
        c_same_egress_exchange: cover (rst_n && issue.enable && capture.enable &&
            issue.egress == 0 && capture.egress == 0 && tx_present[0] && !tx_final[0] &&
            tx_desc[0] == 0 && tx_cell[0] == 0 && issue.cell_ref.desc == desc_id_t'(N_TX) &&
            in_flight[MEM_RD_LATENCY-1].desc == desc_id_t'(N_TX));
        c_repeated_on_all_lanes: cover (rst_n && (&finished_turnover));
    end

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_turnover
        logic [1:0] completed_frames;
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) completed_frames <= 0;
            else if (tx_final[lane]) completed_frames <= completed_frames + 1'b1;
        end
        always @(posedge clk) if (reset_samples == 2 && rst_n) begin
            a_order: assert (!tx_present[lane] || (completed_frames < 3 &&
                tx_desc[lane] == desc_id_t'(lane + N_TX*int'(completed_frames))));
        end
        assign finished_turnover[lane] = completed_frames == 3;
        if (lane == 0) begin : g_promotion
            always @(posedge clk) if (reset_samples == 2 && rst_n)
                c_promotion_with_prefetch: cover (tx_final[lane] && next_owner[lane].present &&
                    capture.enable && capture.egress == tx_id_t'(lane) &&
                    in_flight[MEM_RD_LATENCY-1].desc == next_owner[lane].desc);
        end
    end
endmodule
