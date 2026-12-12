// Production scheduler, TX, links and store. Each reset epoch supplies one
// prewritten 65-byte frame per egress on disjoint two-cell chains.
module memory_tx_composed_formal #(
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
    input logic [N_TX-1:0] ready,
    input logic [63:0] symbolic_bytes
);
    import tm_scheduler_pkg::*;
    localparam int FRAME_START = 2*N_TX + 2;
    localparam int STOP = FRAME_START + N_TX + 1;

    logic [1:0] started = '0;
    logic [5:0] phase;
    logic [63:0] bytes_at_reset;
    queue_schedule_t [N_Q-1:0] queue_config;
    port_schedule_t [N_TX-1:0] port_config;
    queue_publication_t publication, previous_publication;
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

    function automatic cell_id_t address(int lane, bit second);
        if (lane == N_TX-1) return cell_id_t'(N_CELL-2 + int'(second));
        return cell_id_t'(2*lane + int'(second));
    endfunction

    function automatic cell_payload_t image(cell_id_t id);
        for (int word = 0; word < CELL_W/64; word++)
            image[64*word +: 64] = bytes_at_reset ^ 64'(id) ^ (64'(word) << 32);
    endfunction

    always @(posedge clk) begin
        if (started < 2) begin
            assume (!rst_n);
            started <= started + 1'b1;
        end
        if (!rst_n) bytes_at_reset <= symbolic_bytes;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= '0;
            previous_publication <= '0;
        end else begin
            if (phase < 6'(STOP)) phase <= phase + 1'b1;
            previous_publication <= publication;
        end
    end

    always_comb begin
        int write_index, publish_lane;
        write_index = int'(phase) - 1;
        publish_lane = int'(phase) - FRAME_START;
        write_command = '0;
        append_command = '0;
        publication = '0;
        if (rst_n && write_index >= 0 && write_index < 2*N_TX) begin
            write_command = '{1'b1, address(write_index/2, write_index[0]),
                              image(address(write_index/2, write_index[0]))};
            append_command = '{write_index[0], address(write_index/2, 1'b0),
                               write_command.address};
        end
        if (rst_n && publish_lane >= 0 && publish_lane < N_TX)
            publication = '{1'b1, qid_t'(4*publish_lane), desc_id_t'(publish_lane),
                '{rx_id_t'(publish_lane), 16'(publish_lane), address(publish_lane, 1'b0),
                  cell_count_t'(2), 16'd65, 2'd1, 1'b0}};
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

    logic [N_TX-1:0] pending, winner, binding_expected;
    logic [N_TX-1:0] eligible, accepted;
    logic [N_TX-1:0] active;
    logic [N_TX-1:0][1:0] reads;
    logic [N_TX-1:0][3:0] sent;
    tx_id_t cursor;
    typedef struct packed {
        logic live;
        tx_id_t egress;
        tm_memory_tx_pkg::data_slot_t slot;
        cell_id_t address;
    } due_t;
    due_t [MEM_RD_LATENCY-1:0] due;
    tm_memory_tx_pkg::slot_state_t [N_TX-1:0][5:0] state;
    logic [N_TX-1:0][5:0] second_cell;
    logic [N_TX-1:0][5:0] retire_slot;

    always_comb begin
        winner = '0;
        for (int offset = 0; offset < N_TX; offset++)
            if (winner == '0 && pending[(int'(cursor)+offset)%N_TX])
                winner[(int'(cursor)+offset)%N_TX] = 1'b1;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cursor <= '0;
            due <= '0;
        end else begin
            due[0] <= '{issue.enable, issue.egress, issue.slot, issue.cell_ref.address};
            for (int index = 1; index < MEM_RD_LATENCY; index++) due[index] <= due[index-1];
            for (int lane = 0; lane < N_TX; lane++)
                if (winner[lane]) cursor <= tx_id_t'(lane+1);
        end
    end

    always @(posedge clk) if (started == 2) begin
        a_read_presence: assert (issue.enable == (|winner));
        a_arbiter: assert (dut.controller.arbiter.cursor == cursor && dut.controller.grant == winner);
        a_ram_read: assert (ram_read.enable == issue.enable &&
                           (!issue.enable || ram_read.address == issue.cell_ref.address));
        a_route: assert (capture.enable == (rst_n && due[MEM_RD_LATENCY-1].live) &&
            (!capture.enable || {capture.egress, capture.slot} ==
                {due[MEM_RD_LATENCY-1].egress, due[MEM_RD_LATENCY-1].slot}));
        a_due_payload: assert (!capture.enable || capture.data == image(due[MEM_RD_LATENCY-1].address));
        a_write: assert (ram_write == write_command && link_append == append_command);
        c_returns: cover (rst_n && (&tx_final));
        c_outstanding_reset: cover (!rst_n && $past(rst_n && issue.enable));
        c_exchange: cover (rst_n && issue.enable && capture.enable && (|tx_present));
        c_consecutive_issue: cover (rst_n && issue.enable && $past(issue.enable));
        c_maximum_address: cover (rst_n && issue.enable && ram_read.address == cell_id_t'(N_CELL-1));
    end

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        logic final_beat, final_cell;
        logic [63:0] wanted_data;
        logic [2:0] wait_edges;
        logic held;
        egress_t previous_offer;
        assign binding_expected[lane] = rst_n && previous_publication.present &&
            int'(previous_publication.qid) == 4*lane;
        assign pending[lane] = rst_n && active[lane] && reads[lane] < 2;
        assign eligible[lane] = rst_n && active[lane] && (|retire_slot[lane]);
        assign accepted[lane] = eligible[lane] && ready[lane];
        assign final_beat = sent[lane] == 8;
        assign final_cell = final_beat || sent[lane] == 7;
        assign wanted_data = 64'(image(address(lane, sent[lane][3])) >> (64*int'(sent[lane][2:0])));

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                active[lane] <= 0;
                reads[lane] <= 0;
                sent[lane] <= 0;
                wait_edges <= 0;
            end else begin
                if (binding_expected[lane]) active[lane] <= 1;
                if (winner[lane]) reads[lane] <= reads[lane] + 1'b1;
                if (accepted[lane]) begin
                    sent[lane] <= sent[lane] + 1'b1;
                    if (final_beat) active[lane] <= 0;
                end
                if (!pending[lane] || winner[lane]) wait_edges <= 0;
                else wait_edges <= wait_edges + 1'b1;
            end
        end

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                held <= 0;
                previous_offer <= '0;
            end else begin
                held <= eligible[lane] && !ready[lane];
                previous_offer <= egress[lane];
            end
        end

        always @(posedge clk) if (started == 2) begin
            a_binding: assert (binding[lane].present == binding_expected[lane] &&
                (!binding_expected[lane] || binding[lane] == previous_publication));
            a_owner: assert (active_owner[lane].present == (rst_n && active[lane]) &&
                !next_owner[lane].present &&
                (!active[lane] || remaining[lane] == beat_count_t'(9-int'(sent[lane]))));
            a_winner_address: assert (!winner[lane] || (int'(issue.egress) == lane &&
                issue.slot < 6 && issue.cell_ref.desc == desc_id_t'(lane) &&
                issue.cell_ref.position == cell_count_t'(reads[lane]) &&
                issue.cell_ref.address == address(lane, reads[lane][0]) &&
                tx_lookup.enable == (reads[lane] == 0)));
            a_service_bound: assert (!pending[lane] || int'(wait_edges) < N_TX);
            a_presentation: assert (egress[lane].valid == eligible[lane]);
            a_hold: assert (!held || egress[lane] == previous_offer);
            a_offer_data: assert (!eligible[lane] || (egress[lane].beat.data == wanted_data &&
                egress[lane].beat.last == final_beat &&
                egress[lane].beat.keep == (final_beat ? 8'h01 : 8'hff) &&
                egress[lane].length == 65 && egress[lane].tag_value == 16'(lane)));
            a_feedback: assert (accept[lane].beat == accepted[lane] &&
                accept[lane].frame_final == (accepted[lane] && final_beat));
            a_return: assert (tx_present[lane] == (accepted[lane] && final_cell) &&
                tx_final[lane] == (accepted[lane] && final_beat) &&
                (!tx_present[lane] || (tx_cell[lane] == address(lane, sent[lane][3]) &&
                 tx_desc[lane] == desc_id_t'(lane) && tx_qid[lane] == qid_t'(4*lane))));
            c_eligible_stalled: cover (eligible[lane] && sent[lane] == 0 && !ready[lane]);
        end
        for (genvar slot = 0; slot < 6; slot++) begin : g_slot
            logic reserve, fill, retire;
            assign retire_slot[lane][slot] = state[lane][slot] == tm_memory_tx_pkg::BUFFERED &&
                second_cell[lane][slot] == sent[lane][3];
            assign reserve = rst_n && winner[lane] && int'(issue.slot) == slot;
            assign fill = rst_n && due[MEM_RD_LATENCY-1].live &&
                int'(due[MEM_RD_LATENCY-1].egress) == lane &&
                int'(due[MEM_RD_LATENCY-1].slot) == slot;
            assign retire = accepted[lane] && final_cell && retire_slot[lane][slot];
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    state[lane][slot] <= tm_memory_tx_pkg::FREE;
                    second_cell[lane][slot] <= 0;
                end else if (reserve) begin
                    state[lane][slot] <= tm_memory_tx_pkg::OUTSTANDING;
                    second_cell[lane][slot] <= reads[lane][0];
                end else if (fill) state[lane][slot] <= tm_memory_tx_pkg::BUFFERED;
                else if (retire) state[lane][slot] <= tm_memory_tx_pkg::FREE;
            end
            always @(posedge clk) if (started == 2) begin
                a_slot_disjoint: assert ($onehot0({reserve, fill, retire}));
                a_slot_domain: assert ((!reserve || state[lane][slot] == tm_memory_tx_pkg::FREE) &&
                                       (!fill || state[lane][slot] == tm_memory_tx_pkg::OUTSTANDING));
                a_physical_enables: assert (dut.controller.g_tx[lane].slots.g_slot[slot].reserve_here == reserve &&
                    dut.controller.g_tx[lane].slots.g_slot[slot].capture_here == fill &&
                    dut.controller.g_tx[lane].slots.g_slot[slot].retire_here == retire);
                a_physical_state: assert (dut.controller.g_tx[lane].slots.state[slot] == state[lane][slot]);
                a_physical_write: assert (state[lane][slot] != tm_memory_tx_pkg::BUFFERED ||
                    dut.controller.g_tx[lane].slots.payload[slot] == image(address(lane, second_cell[lane][slot])));
            end
        end
    end
endmodule
