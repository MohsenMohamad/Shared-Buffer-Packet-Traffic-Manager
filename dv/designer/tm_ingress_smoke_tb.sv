module tm_ingress_smoke_tb #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
    ,
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_ingress_types.svh"
) ();
    import tm_multi_fixed::*;
    import tm_scheduler_pkg::*;

    localparam int WARM = 2048;
    localparam int STOP = 11264;
    localparam int RATE = STOP - WARM;
    localparam logic [7:0][15:0] MIXED = {
        16'd513, 16'd61, 16'd1518, 16'd129, 16'd64, 16'd1536, 16'd65, 16'd60
    };

    logic clk = 1'b0;
    always #5 clk = !clk;
    logic rst_n, run_enable, dynamic_policy;
    ingress_t [N_RX-1:0] ingress;
    logic [N_RX-1:0] ingress_ready, capture_push;
    logic [N_RX-1:0][7:0] capture_class;
    disposition_t [N_RX-1:0] disposition;
    admission_policy_t [N_Q-1:0] policy;
    queue_schedule_t [N_Q-1:0] queue_config;
    port_schedule_t [N_TX-1:0] port_config;
    logic [N_TX-1:0] egress_ready;
    egress_t [N_TX-1:0] egress;
    logic initialized, running, idle;
    cell_count_t free_cells, unreserved, reserved_free;
    desc_count_t free_desc;
    cell_count_t [N_Q-1:0] held;
    admission_decision_t [N_RX-1:0] decision;
    queue_publication_t publication;
    bit run_staging_probe, staging_probe_complete;

    tm_packet_datapath_with_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (.*);
    tm_ingress_staging_probe #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) staging_probe (
        .clk, .rst_n, .active(run_staging_probe), .complete(staging_probe_complete)
    );

    typedef struct packed {
        ingress_metadata_t metadata;
        stream_beat_t beat;
        logic mark;
    } expected_beat_t;

    expected_beat_t expected_beats [N_RX][$];
    disposition_t expected_status [N_RX][$];
    typedef struct packed {
        ingress_t offer;
        bit first;
        disposition_code_t code;
    } directed_beat_t;
    directed_beat_t directed_input [N_RX][$];
    egress_t [N_TX-1:0] held_offer;
    logic [N_TX-1:0] previously_stalled;
    ingress_metadata_t [N_RX-1:0] first_metadata;
    logic [N_RX-1:0][31:0] beat_index, length, sequence_number;
    logic [N_RX-1:0][31:0] in_frames, status_frames, out_frames, published;
    logic [N_RX-1:0][31:0] in_beats, out_beats, in_bytes, out_bytes;
    logic [N_RX-1:0][31:0] measured_capture, measured_transfer, window_blocked, window_idle;
    logic [N_RX-1:0][31:0] measured_in_bytes, measured_out_bytes;
    logic [N_RX-1:0][31:0] peak_capture, peak_stage, peak_status;
    int unsigned peak_cells, edge_index;
    int unsigned seed;
    logic [31:0] random_state;
    logic [63:0] signature;
    int replay_in, replay_out;
    int unsigned max_cleanup, cleanup_edges, cleanup_cells, abort_count;
    int unsigned prefix_abort_writes, reject_older_writes, reject_neighbor_writes;
    int unsigned older_write_on_abort, gap_writes;
    bit directed_ownership, expect_abort_successor, successor_publish;
    bit [N_RX-1:0] head_wrapped;
    localparam logic [63:0] FNV = 64'h00000100000001b3;

    function automatic int unsigned count_keep(input logic [7:0] keep);
        return $countones(keep);
    endfunction

    function automatic int unsigned frame_bytes(input int workload, input int unsigned frame);
        case (workload)
            0: return 60;
            1: return 65;
            2: return 1536;
            3: return int'(MIXED[frame % 8]);
            default: return MIN_FRAME_BYTES + int'(random_state[15:0]) %
                (MAX_FRAME_BYTES - MIN_FRAME_BYTES + 1);
        endcase
    endfunction

    function automatic logic [31:0] next_random(input logic [31:0] value);
        logic [31:0] result;
        result = value ^ (value << 13);
        result ^= result >> 17;
        return result ^ (result << 5);
    endfunction

    function automatic ingress_t packet_beat(input int port, input int unsigned bytes,
        input int unsigned beat_number, input int unsigned frame);
        ingress_t result;
        int unsigned remaining;
        remaining = bytes - 8*beat_number;
        result.valid = 1'b1;
        result.beat.last = remaining <= 8;
        result.beat.keep = remaining >= 8 ? 8'hff : 8'((9'd1 << remaining) - 9'd1);
        result.metadata = '{
            length: 16'(bytes), destination: 8'((port+1) % N_TX), traffic_class: 8'd0,
            tag_value: 16'(frame % 11), original_ecn: 2'(frame)
        };
        if (beat_number != 0) result.metadata = '1;
        for (int byte_lane = 0; byte_lane < 8; byte_lane++)
            result.beat.data[8*byte_lane +: 8] =
                8'(seed + 47*port + 29*frame + 11*beat_number + byte_lane);
        return result;
    endfunction

    task automatic expect_status(input int port, input ingress_metadata_t meta,
        input disposition_code_t code);
        expected_status[port].push_back('{
            valid: 1'b1, code: code, length: meta.length, destination: meta.destination,
            traffic_class: meta.traffic_class, tag_value: meta.tag_value
        });
    endtask

    task automatic monitor_edge(input bit perf);
        expected_beat_t want;
        disposition_t status;
        int source;
        bit capture, transfer;
        for (int port = 0; port < N_RX; port++) begin
            capture = ingress[port].valid && ingress_ready[port];
            assert (capture == capture_push[port]) else $fatal(1, "capture event");
            if (disposition[port].valid) begin
                assert (expected_status[port].size() != 0)
                    else $fatal(1, "unexpected status p=%0d edge=%0d", port, edge_index);
                status = expected_status[port].pop_front();
                assert (disposition[port] == status) else
                    $fatal(1, "status p=%0d edge=%0d expected=%h actual=%h",
                        port, edge_index, status, disposition[port]);
                status_frames[port]++;
                signature = (signature ^ 64'(status)) * FNV;
            end
            if (perf && edge_index >= WARM && edge_index < STOP) begin
                if (capture) begin
                    measured_capture[port]++;
                    measured_in_bytes[port] += count_keep(ingress[port].beat.keep);
                end
                if (ingress[port].valid && !ingress_ready[port]) window_blocked[port]++;
            end
        end
        if (publication.present) published[publication.metadata.source]++;
        if (dut.datapath.cleanup_present) cleanup_edges++;
        if (dut.datapath.cleanup_has_cell) cleanup_cells++;
        if (dut.datapath.cleanup_done) abort_count++;
        if (int'(dut.datapath.cleanup_released) > max_cleanup)
            max_cleanup = int'(dut.datapath.cleanup_released);

        for (int port = 0; port < N_TX; port++) begin
            if (previously_stalled[port])
                assert (egress[port] == held_offer[port]) else $fatal(1, "held egress p=%0d", port);
            previously_stalled[port] = egress[port].valid && !egress_ready[port];
            held_offer[port] = egress[port];
            transfer = egress[port].valid && egress_ready[port];
            if (perf && edge_index >= WARM && edge_index < STOP) begin
                if (transfer) begin
                    measured_transfer[port]++;
                    measured_out_bytes[port] += count_keep(egress[port].beat.keep);
                end
                if (egress_ready[port] && !egress[port].valid) window_idle[port]++;
            end
            if (transfer) begin
                source = (port + N_RX - 1) % N_RX;
                assert (expected_beats[source].size() != 0) else
                    $fatal(1, "unoffered output p=%0d edge=%0d", port, edge_index);
                want = expected_beats[source].pop_front();
                assert (egress[port].source == rx_id_t'(source) &&
                    egress[port].destination == tx_id_t'(port) &&
                    egress[port].traffic_class == class_id_t'(want.metadata.traffic_class) &&
                    egress[port].length == want.metadata.length &&
                    egress[port].tag_value == want.metadata.tag_value &&
                    egress[port].original_ecn == want.metadata.original_ecn &&
                    egress[port].mark_request == want.mark &&
                    egress[port].beat.keep == want.beat.keep && egress[port].beat.last == want.beat.last)
                    else $fatal(1, "egress metadata p=%0d edge=%0d frame=%0d", port, edge_index,
                                out_frames[port]);
                for (int lane = 0; lane < 8; lane++)
                    if (want.beat.keep[lane])
                        assert (egress[port].beat.data[8*lane +: 8] == want.beat.data[8*lane +: 8])
                            else $fatal(1, "egress payload p=%0d edge=%0d lane=%0d", port,
                                        edge_index, lane);
                out_beats[port]++;
                out_bytes[port] += count_keep(want.beat.keep);
                if (want.beat.last) out_frames[port]++;
                signature = (signature ^ want.beat.data ^ 64'(edge_index)) * FNV;
            end
        end
        if ((N_CELL-int'(free_cells)) > peak_cells) peak_cells = (N_CELL-int'(free_cells));
        edge_index++;
    endtask

    for (genvar port = 0; port < N_RX; port++) begin : g_peaks
        always @(posedge clk) begin
            if (rst_n && running) begin
                if (int'(dut.datapath.rx.g_ingress[port].lane.capture_count_q) > peak_capture[port])
                    peak_capture[port] = int'(dut.datapath.rx.g_ingress[port].lane.capture_count_q);
                if (int'(dut.datapath.rx.g_ingress[port].lane.stage_used) > peak_stage[port])
                    peak_stage[port] = int'(dut.datapath.rx.g_ingress[port].lane.stage_used);
                if (int'(dut.datapath.rx.g_ingress[port].lane.status_count_q) > peak_status[port])
                    peak_status[port] = int'(dut.datapath.rx.g_ingress[port].lane.status_count_q);
                if (directed_ownership && dut.datapath.rx.g_ingress[port].lane.write_take &&
                    dut.datapath.rx.g_ingress[port].lane.stage_head_q == 2'(RX_STAGING_CELLS-1))
                    head_wrapped[port] = 1'b1;
            end
        end
    end

    // Observe the arbitration overlap separately from the stream scoreboard.
    always @(posedge clk) begin
        if (rst_n && running && directed_ownership) begin
            if (dut.datapath.rx.g_ingress[N_RX-1].lane.abort_mark &&
                dut.datapath.rx.g_ingress[N_RX-1].lane.write_take) begin
                prefix_abort_writes++;
                $display("INGRESS_STAGING_EVENT own-prefix-write edge=%0d", edge_index);
            end
            if (dut.datapath.rx.g_ingress[1].lane.write_take) begin
                if (dut.datapath.rx.g_ingress[1].lane.drain_q) begin
                    reject_older_writes++;
                    if (!ingress[1].valid) gap_writes++;
                    $display("INGRESS_STAGING_EVENT older-write-in-drain edge=%0d", edge_index);
                end
                else reject_neighbor_writes++;
                if (dut.datapath.rx.g_ingress[1].lane.abort_mark &&
                    dut.datapath.rx.g_ingress[1].lane.staged_head.final_cell)
                    older_write_on_abort++;
            end
            if (expect_abort_successor) begin
                if (successor_publish) begin
                    assert (publication.present && publication.metadata.source == rx_id_t'(N_RX-1) &&
                        publication.metadata.cells == cell_count_t'(1) && publication.metadata.length == 16'd64)
                        else $fatal(1, "missing next-edge successor publication");
                end
                successor_publish = dut.datapath.rx.g_ingress[N_RX-1].lane.final_write.present;
                if (successor_publish) begin
                    assert (dut.datapath.rx.g_ingress[N_RX-1].lane.staged_head.position == '0 &&
                        dut.ram_write.enable) else $fatal(1, "successor was not a position-zero RAM write");
                end
            end
        end
    end

    task automatic reset_and_start();
        @(negedge clk);
        #1 rst_n = 1'b0;
        ingress = '0;
        run_enable = 1'b0;
        previously_stalled = '0;
        #1;
        assert (!initialized && !(|ingress_ready) && disposition == '0 &&
            !dut.ram_write.enable && !dut.ram_read.enable) else $fatal(1, "reset suppression");
        for (int port = 0; port < N_TX; port++)
            assert (!egress[port].valid) else $fatal(1, "reset egress valid");
        repeat (2) @(posedge clk);
        #1 rst_n = 1'b1;
        @(posedge clk);
        assert (!initialized && !running && free_cells == '0) else $fatal(1, "early init");
        #1;
        assert (initialized && idle && !running && free_cells == cell_count_t'(N_CELL))
            else $fatal(1, "initialization");
        @(negedge clk);
        run_enable = 1'b1;
        @(posedge clk);
        assert (!running && !(|ingress_ready)) else $fatal(1, "early RUN");
        #1;
        assert (running && (&ingress_ready)) else $fatal(1, "registered RUN");
        edge_index = 0;
    endtask

    task automatic drive_frames(input int workload);
        bit perf, start_new, any_offer, finished;
        int unsigned limit;
        int tx;
        perf = workload >= 0;
        limit = perf ? 0 : 44;
        for (int step = 0; step < STOP + 3000; step++) begin
            @(negedge clk);
            egress_ready = '1;
            if (!perf) begin
                for (int port = 0; port < N_TX; port++) begin
                    random_state = next_random(random_state);
                    egress_ready[port] = random_state[2:0] != 3'd0;
                end
            end
            any_offer = 1'b0;
            finished = 1'b1;
            for (int port = 0; port < N_RX; port++) begin
                if (length[port] == 0) begin
                    random_state = next_random(random_state);
                    start_new = perf ? step < STOP :
                        (sequence_number[port] < limit && expected_beats[port].size() == 0 &&
                         (random_state[1:0] != 2'd0));
                    if (start_new) length[port] = frame_bytes(workload, sequence_number[port]);
                end
                if (sequence_number[port] != limit) finished = 1'b0;
                ingress[port] = '0;
                if (length[port] != 0) begin
                    ingress[port] = packet_beat(port, length[port], beat_index[port], sequence_number[port]);
                    any_offer = 1'b1;
                end
            end
            if (!any_offer && idle && (perf ? step >= STOP : finished)) break;
            @(posedge clk);
            for (int port = 0; port < N_RX; port++) begin
                if (ingress[port].valid && ingress_ready[port]) begin
                    if (beat_index[port] == 0) begin
                        first_metadata[port] = ingress[port].metadata;
                        expect_status(port, ingress[port].metadata, COMMITTED);
                    end
                    expected_beats[port].push_back('{
                        metadata: first_metadata[port], beat: ingress[port].beat,
                        mark: !perf && (^first_metadata[port].original_ecn)
                    });
                    in_beats[port]++;
                    in_bytes[port] += count_keep(ingress[port].beat.keep);
                    if (ingress[port].beat.last) begin
                        in_frames[port]++;
                        sequence_number[port]++;
                        length[port] = 0;
                        beat_index[port] = 0;
                    end else beat_index[port]++;
                end
            end
            monitor_edge(perf);
        end
        assert (idle && free_cells == cell_count_t'(N_CELL) && unreserved == cell_count_t'(N_CELL)
            && reserved_free == '0 && free_desc == desc_count_t'(N_DESC) && held == '0)
            else $fatal(1, "drain incomplete");
        for (int port = 0; port < N_RX; port++) begin
            tx = (port+1) % N_TX;
            $display("INGRESS_COUNTS workload=%0d input=%0d output=%0d cap=%0d tx=%0d blocked=%0d idle=%0d in_win_bytes=%0d out_win_bytes=%0d frames=%0d in_bytes=%0d out_bytes=%0d peak=%0d/%0d/%0d pool=%0d",
                workload, port, tx, measured_capture[port], measured_transfer[tx],
                window_blocked[port], window_idle[tx], measured_in_bytes[port],
                measured_out_bytes[tx], in_frames[port], in_bytes[port], out_bytes[tx],
                peak_capture[port], peak_stage[port], peak_status[port], peak_cells);
            assert (expected_beats[port].size() == 0 && expected_status[port].size() == 0 &&
                in_frames[port] == out_frames[tx] && in_frames[port] == published[port] &&
                in_frames[port] == status_frames[port] && in_beats[port] == out_beats[tx] &&
                in_bytes[port] == out_bytes[tx] && in_frames[port] != 0)
                else $fatal(1, "frame accounting p=%0d", port);
        end
        if (perf) begin
            for (int port = 0; port < N_RX; port++)
                assert (measured_capture[port] == RATE && measured_transfer[port] == RATE)
                    else $fatal(1, "PERF-01 p=%0d", port);
        end
    endtask

    task automatic directed_header(input ingress_t beat, input disposition_code_t code);
        @(negedge clk);
        ingress[0] = beat;
        @(posedge clk);
        assert (ingress_ready[0]) else $fatal(1, "directed capture");
        expect_status(0, beat.metadata, code);
        monitor_edge(1'b0);
        @(negedge clk);
        ingress = '0;
        repeat (12) begin
            @(posedge clk);
            monitor_edge(1'b0);
        end
        assert (idle && expected_status[0].size() == 0) else $fatal(1, "directed drain");
    endtask

    task automatic queue_directed(input int port, input int bytes, input int frame,
        input disposition_code_t code, input int early_last = -1, input int gap_after = -1);
        directed_beat_t item;
        for (int index = 0; index < (bytes+7)/8; index++) begin
            item = '{offer: packet_beat(port, bytes, index, frame), first: index == 0, code: code};
            if (early_last == index) item.offer.beat.last = 1'b1;
            if (code == BAD_ROUTE && item.first) item.offer.metadata.destination = 8'hff;
            directed_input[port].push_back(item);
            if (item.offer.beat.last) break;
            if (index == gap_after) repeat (2) directed_input[port].push_back('0);
        end
    endtask

    task automatic drive_directed(input int reset_case = 0);
        directed_beat_t item;
        bit empty_input, reset_point;
        for (int step = 0; step < 500; step++) begin
            @(negedge clk);
            empty_input = 1'b1;
            ingress = '0;
            for (int port = 0; port < N_RX; port++) begin
                if (directed_input[port].size() != 0) begin
                    empty_input = 1'b0;
                    ingress[port] = directed_input[port][0].offer;
                end
            end
            if (empty_input && idle) break;
            @(posedge clk);
            for (int port = 0; port < N_RX; port++) begin
                if (directed_input[port].size() != 0 &&
                    (!ingress[port].valid || ingress_ready[port])) begin
                    item = directed_input[port].pop_front();
                    if (item.offer.valid && item.first) begin
                        expect_status(port, item.offer.metadata, item.code);
                        first_metadata[port] = item.offer.metadata;
                    end
                    if (item.offer.valid && item.code == COMMITTED)
                        expected_beats[port].push_back('{
                            metadata: first_metadata[port], beat: item.offer.beat, mark: 1'b0
                        });
                end
            end
            monitor_edge(1'b0);
            #1;
            reset_point = (reset_case == 1 && dut.datapath.rx.g_ingress[0].lane.staged_ready) ||
                (reset_case == 2 && dut.datapath.cleanup_present && dut.datapath.cleanup_has_cell);
            if (reset_point) break;
        end
        if (reset_case != 0) begin
            assert (reset_point) else $fatal(1, "directed reset point not reached");
            for (int port = 0; port < N_RX; port++) begin
                directed_input[port].delete();
                expected_beats[port].delete();
                expected_status[port].delete();
            end
            reset_and_start();
            return;
        end
        for (int port = 0; port < N_RX; port++) begin
            assert (directed_input[port].size() == 0 && expected_beats[port].size() == 0 &&
                expected_status[port].size() == 0) else $fatal(1, "directed observations p=%0d", port);
        end
        assert (idle && free_cells == cell_count_t'(N_CELL) && unreserved == cell_count_t'(N_CELL) &&
            reserved_free == '0 && free_desc == desc_count_t'(N_DESC) && held == '0)
            else $fatal(1, "directed resource drain");
    endtask

    task automatic staging_ownership(input int scenario);
        case (scenario)
            0, 1: begin
                queue_directed(N_RX-1, 129, 0, FRAME_ERROR, scenario == 0 ? 8 : 0);
                // packet_beat uses frame % 11 as the tag. Change the data and reuse the tag.
                queue_directed(N_RX-1, 64, 11, COMMITTED);
            end
            2, 3: begin
                queue_directed(0, 60, 0, COMMITTED);
                queue_directed(1, 60, 1, COMMITTED);
                queue_directed(1, 60, 2, BAD_ROUTE, scenario == 2 ? 2 : 0);
            end
            4: begin
                for (int port = 0; port < N_RX; port++) queue_directed(port, 60, port, COMMITTED);
                queue_directed(1, 60, 7, BAD_ROUTE, 2, 0);
                queue_directed(1, 60, 8, BAD_ROUTE, 0);
                queue_directed(1, 64, 9, COMMITTED);
            end
            5: begin
                // Repeat the all-port bursts after draining to reuse status slots
                // and descriptors. Stay below the small profile's eight descriptors.
                for (int burst = 0; burst < 9; burst++) begin
                    for (int port = 0; port < N_RX; port++) begin
                        for (int frame = 0; frame < (N_RX == 2 ? 3 : 16); frame++)
                            queue_directed(port, 60, 16*burst+frame, COMMITTED);
                    end
                    drive_directed();
                end
            end
            6: begin
                queue_directed(0, 60, 0, COMMITTED);
                queue_directed(1, 60, 1, COMMITTED);
                directed_input[1].push_back('0);
                queue_directed(1, 129, 2, FRAME_ERROR, 0);
                queue_directed(1, 60, 3, BAD_ROUTE, 0);
                queue_directed(1, 64, 4, COMMITTED);
            end
            7, 8: begin
                if (scenario == 7) queue_directed(0, 64, 1, COMMITTED);
                else queue_directed(0, 129, 1, FRAME_ERROR, 8);
                drive_directed(scenario == 7 ? 1 : 2);
                queue_directed(0, 64, 12, COMMITTED);
            end
            10: begin
                // Let both closed prefix cells commit before delivering the bad beat.
                queue_directed(N_RX-1, 192, 0, FRAME_ERROR, 16, 15);
                queue_directed(N_RX-1, 64, 11, COMMITTED);
            end
            default: $fatal(1, "unknown staging scenario %0d", scenario);
        endcase
        drive_directed();
        if (scenario <= 1) begin
            assert (prefix_abort_writes == (scenario == 0 ? 1 : 0) && abort_count == 1 &&
                cleanup_edges == 1 && cleanup_cells == (scenario == 0 ? 1 : 0) &&
                max_cleanup == 3 && published[N_RX-1] == 1)
                else $fatal(1, "abort prefix, cleanup or publication absent");
        end else if (scenario <= 3) begin
            assert (reject_older_writes == (scenario == 2 ? 1 : 0) &&
                reject_neighbor_writes == (scenario == 3 ? 1 : 0) &&
                published[0] == 1 && published[1] == 1 && abort_count == 0)
                else $fatal(1, "older final write, rejection or publication absent");
        end else if (scenario == 4) begin
            assert (gap_writes == 1 && reject_older_writes == 1 && published[1] == 2)
                else $fatal(1, "older write during rejected source gap absent");
        end else if (scenario == 5) begin
            assert (&head_wrapped) else $fatal(1, "staging wrap absent");
        end else if (scenario == 6) begin
            assert (older_write_on_abort == 1 && abort_count == 1 && published[0] == 1 && published[1] == 2)
                else $fatal(1, "older write on younger abort absent");
        end else if (scenario == 10) begin
            assert (prefix_abort_writes == 0 && abort_count == 1 && cleanup_cells == 2 &&
                cleanup_edges == 2 && max_cleanup == 3 && published[N_RX-1] == 1)
                else $fatal(1, "multi-cell committed prefix cleanup absent");
        end else begin
            assert (published[0] == 1) else $fatal(1, "missing post-reset publication");
        end
        $display("INGRESS_STAGING_CASE scenario=%0d prefix_abort=%0d reject_overlap=%0d source_gap=%0d older_abort=%0d wraps=%b",
            scenario, prefix_abort_writes, reject_older_writes, gap_writes, older_write_on_abort,
            head_wrapped);
    endtask

    task automatic malformed_prefix();
        @(negedge clk);
        for (int port = 0; port < N_RX; port++) begin
            ingress[port] = packet_beat(port, 129, 0, 0);
            expect_status(port, ingress[port].metadata, FRAME_ERROR);
        end
        for (int index = 0; index <= 16; index++) begin
            @(posedge clk);
            assert (&ingress_ready) else $fatal(1, "prefix input blocked");
            monitor_edge(1'b0);
            @(negedge clk);
            for (int port = 0; port < N_RX; port++) begin
                ingress[port] = index == 16 ? '0 : packet_beat(port, 129, index+1, 0);
                if (index == 15) ingress[port].beat.last = 1'b0;
            end
        end
        repeat (16) begin
            @(posedge clk);
            monitor_edge(1'b0);
        end
        assert (!idle && unreserved == cell_count_t'(N_CELL) && free_cells == cell_count_t'(N_CELL)
            && cleanup_edges == N_RX+1 && max_cleanup == 3 && abort_count == N_RX)
            else $fatal(1, "cleanup before TLAST idle=%0b U=%0d F=%0d grants=%0d release=%0d done=%0d",
                idle, unreserved, free_cells, cleanup_edges, max_cleanup, abort_count);
        @(negedge clk);
        for (int port = 0; port < N_RX; port++) begin
            assert (expected_status[port].size() == 0) else $fatal(1, "undelivered abort");
            ingress[port] = packet_beat(port, 60, 0, 0);
            ingress[port].beat.last = 1'b1;
        end
        @(posedge clk);
        monitor_edge(1'b0);
        @(negedge clk);
        ingress = '0;
        repeat (3) @(posedge clk);
        assert (idle) else $fatal(1, "drain ends on serviced TLAST");
    endtask

    task automatic rotated_batch();
        disposition_code_t code;
        // Start at zero with a rejection hole. Two legal headers target qid 4
        // with just two credits; only the first can reserve. The last primary
        // lane still grants on a different queue.
        @(negedge clk);
        run_enable = 1'b0;
        repeat (2) @(negedge clk);
        dynamic_policy = 1'b0;
        policy[4].limit = cell_count_t'(2);
        reset_and_start();
        @(negedge clk);
        for (int port = 0; port < N_RX; port++) begin
            ingress[port] = packet_beat(port, 65, 0, 4+port);
            ingress[port].beat.last = 1'b1;
            ingress[port].metadata.destination = 8'd1;
            if (port == 0) ingress[port].metadata.traffic_class = 8'h80;
            if (port == 3) ingress[port].metadata.destination = 8'd0;
            case (port)
                0: code = BAD_ROUTE;
                2: code = QUEUE_LIMIT;
                default: code = FRAME_ERROR;
            endcase
            expect_status(port, ingress[port].metadata, code);
        end
        @(posedge clk);
        assert (&ingress_ready && !decision[0].present) else $fatal(1, "registered header");
        monitor_edge(1'b0);
        @(negedge clk);
        ingress = '0;
        @(posedge clk);
        for (int port = 0; port < N_RX; port++) begin
            assert (decision[port].present && decision[port].ingress == rx_id_t'(port))
                else $fatal(1, "dense initial admission order");
            assert (decision[port].result == ((port == 1 || port == 3) ? RX_GRANT : RX_REJECT))
                else $fatal(1, "same-queue prefix disposition");
        end
        monitor_edge(1'b0);
        repeat (8) begin
            @(posedge clk);
            monitor_edge(1'b0);
        end
        assert (idle) else $fatal(1, "batch cleanup");
    endtask

    initial begin : main
        int workload, staging_case;
        logic [63:0] replay_signature;
        string replay_path;
        ingress_t bad_header;
        workload = -1;
        seed = 17;
        staging_case = -1;
        if ($value$plusargs("seed=%d", seed)) begin end
        if ($value$plusargs("workload=%d", workload)) begin end
        if ($value$plusargs("staging_case=%d", staging_case)) begin end
        directed_ownership = staging_case >= 0;
        expect_abort_successor = staging_case inside {0, 1};
        random_state = seed;
        signature = 64'hcbf29ce484222325;
        if ($value$plusargs("replay_out=%s", replay_path)) begin
            replay_out = $fopen(replay_path, "w");
            assert (replay_out != 0) else $fatal(1, "cannot write replay evidence");
        end
        if ($value$plusargs("replay_in=%s", replay_path)) begin
            replay_in = $fopen(replay_path, "r");
            assert (replay_in != 0) else $fatal(1, "cannot read replay evidence");
        end
        rst_n = 1'b1;
        egress_ready = '1;
        for (int queue = 0; queue < N_Q; queue++) begin
            policy[queue] = '{limit: cell_count_t'(N_CELL), minimum: '0, alpha: '0,
                ecn_enable: workload < 0, ecn_threshold: cell_count_t'(1)};
            if (staging_case >= 0) policy[queue].ecn_enable = 1'b0;
            if (staging_case inside {0, 1}) policy[queue].limit = cell_count_t'(16);
            queue_config[queue] = '{quantum: 13'd1536, bucket: '0};
        end
        for (int port = 0; port < N_TX; port++)
            port_config[port] = '{mode: PACKET_RR, strict_class: '0, bucket: '0};
        reset_and_start();
        if (staging_case >= 0) begin
            if (staging_case == 9) begin
                run_staging_probe = 1'b1;
                for (int cycle = 0; cycle < 100 && !staging_probe_complete; cycle++) @(negedge clk);
                assert (staging_probe_complete) else $fatal(1, "suffix probe timed out");
            end else staging_ownership(staging_case);
            $display("INGRESS_SMOKE_COMPLETE staging_case=%0d", staging_case);
            $finish;
        end
        drive_frames(workload);
        if (workload < 0) begin
            cleanup_edges = 0;
            abort_count = 0;
            malformed_prefix();
            bad_header = packet_beat(0, 60, 0, 31);
            bad_header.metadata.destination = 8'h80;
            bad_header.metadata.length = 16'h8000;
            bad_header.beat.last = 1'b1;
            directed_header(bad_header, BAD_ROUTE);
            bad_header.metadata.destination = 8'd1;
            directed_header(bad_header, BAD_LENGTH);
            @(negedge clk);
            run_enable = 1'b0;
            repeat (2) @(negedge clk);
            assert (idle && !running) else $fatal(1, "idle stop");
            dynamic_policy = 1'b1;
            policy[4].minimum = cell_count_t'(1);
            policy[0].minimum = cell_count_t'(N_CELL-4);
            policy[4].alpha = 13'd127;
            run_enable = 1'b1;
            bad_header.metadata.length = 16'd65;
            directed_header(bad_header, QUEUE_LIMIT);
            @(negedge clk);
            run_enable = 1'b0;
            repeat (2) @(negedge clk);
            policy[4].alpha = 13'd128;
            run_enable = 1'b1;
            directed_header(bad_header, FRAME_ERROR);

            // Cancel an admitted incomplete frame by resetting between edges.
            @(negedge clk);
            ingress[0] = packet_beat(0, 65, 0, 9);
            @(posedge clk);
            @(negedge clk);
            ingress = '0;
            @(posedge clk);
            #1;
            assert (free_desc == desc_count_t'(N_DESC-1)) else $fatal(1, "reset setup");
            reset_and_start();
            repeat (10) begin
                @(posedge clk);
                assert (disposition == '0 && idle) else $fatal(1, "stale frame");
                for (int port = 0; port < N_TX; port++)
                    assert (!egress[port].valid) else $fatal(1, "stale egress");
            end
            rotated_batch();
        end
        if (replay_out != 0) begin
            $fdisplay(replay_out, "%016h", signature);
            $fclose(replay_out);
        end
        if (replay_in != 0) begin
            assert ($fscanf(replay_in, "%h", replay_signature) == 1 &&
                replay_signature == signature) else $fatal(1, "seed replay");
            $fclose(replay_in);
        end
        $display("INGRESS_SMOKE_COMPLETE seed=%0d workload=%0d signature=%016h",
                 seed, workload, signature);
        $finish;
    end
endmodule
