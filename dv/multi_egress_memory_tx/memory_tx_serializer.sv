// This boundary models cell visibility explicitly for the contract's late
// handoff witnesses. The normal fixture uses only full TX arbitration.
module memory_tx_serializer_witness #(
    parameter int PROFILE = 0,
    parameter int LATENCY = 1
)(input logic clk, output bit done);
    import memory_tx_model_pkg::*;

    localparam logic [63:0] FIRST_WORD = 64'h7766554433221100;
    localparam logic [63:0] HEAD_FINAL = 64'h3f3e3d3c3b3a3938;
    localparam cell_data_t HEAD = {HEAD_FINAL, 384'b0, FIRST_WORD};
    localparam cell_data_t TAIL = 512'h64;

    bit reset_n, ready, capture_head, capture_tail;
    bit head_visible, tail_visible, expected_eligible;
    int beat_index;
    offer_t output_beat;
    metadata_t metadata;
    memory_tx_model oracle;

`ifdef MEMORY_TX_PRODUCTION
    accept_t serializer_accept;
    logic serializer_cell_final;
    logic visible;
    assign visible = reset_n && ((beat_index < 8 && head_visible) ||
                                (beat_index == 8 && tail_visible));
    memory_tx_serializer_dut #(.PROFILE(PROFILE), .MEM_RD_LATENCY(LATENCY)) serializer (
        .clk, .rst_n(reset_n), .visible, .ready,
        .data(beat_index < 8 ? HEAD : TAIL), .metadata, .remaining(8'(9 - beat_index)),
        .observed(output_beat), .accepted(serializer_accept), .retired(serializer_cell_final)
    );
`else
    always_comb begin
        output_beat = '0;
        if (reset_n && ((beat_index < 8 && head_visible) ||
                        (beat_index == 8 && tail_visible))) begin
            output_beat.valid = 1;
            output_beat.metadata = metadata;
            output_beat.last = beat_index == 8;
            output_beat.keep = output_beat.last ? 8'h01 : 8'hff;
            output_beat.data = output_beat.last ? TAIL[63:0] : HEAD[64*beat_index +: 64];
        end
    end
`endif

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            head_visible <= 0;
            tail_visible <= 0;
            beat_index <= 0;
        end else begin
            if (capture_head) head_visible <= 1;
            if (capture_tail) tail_visible <= 1;
`ifdef MEMORY_TX_PRODUCTION
            if (visible && ready) beat_index <= beat_index + 1;
`else
            if (output_beat.valid && ready) beat_index <= beat_index + 1;
`endif
        end
    end

    edge_valid: assert property (@(posedge clk) disable iff (!reset_n)
        expected_eligible |-> output_beat.valid);
    edge_hold: assert property (@(posedge clk) disable iff (!reset_n)
        output_beat.valid && !ready |=> output_beat.valid && $stable(output_beat));

    function automatic string compare(offer_t observed, offer_t expected);
        if (observed.valid != expected.valid) return "MEM-09";
        if (observed.valid && observed.keep !== expected.keep) return "KEEP";
        if (observed.valid && observed.last !== expected.last) return "LAST";
        if (observed.valid && observed !== expected) return "SERIALIZER_RECORD";
        return "";
    endfunction

    task automatic observe_edge(bit head, bit tail, bit sink_ready,
                                bit hand_valid, bit hand_final = 0);
        tx_edge_t sample;
        expectation_t expected;
        offer_t observed, altered;
        string detector, required_detector;
        @(negedge clk);
        capture_head = head;
        capture_tail = tail;
        ready = sink_ready;
        sample = '0;
        sample.caller.reset_n = 1;
        sample.caller.initialized = 1;
        sample.caller.running = 1;
        sample.caller.ready[0] = sink_ready;
        expected = oracle.predict(sample);
        expected_eligible = expected.offer[0].valid;
        @(posedge clk);
        observed = output_beat;
        sample.stream.offer[0] = observed;
        detector = compare(observed, expected.offer[0]);
        if (detector != "" && $value$plusargs("TX_PLANT_DETECTOR=%s", required_detector) &&
            detector == required_detector) begin
            $display("MEMORY_TX_RTL_MUTATION_PASS detector=%s beat=%0d", detector, beat_index);
            $finish;
            return;
        end
        if (detector != "" ||
            observed.valid != hand_valid || observed.last != hand_final)
            $fatal(1, "Serializer witness mismatch at beat %0d", beat_index);
`ifdef MEMORY_TX_PRODUCTION
        if (serializer_accept !== expected.accept[0] ||
            serializer_cell_final !== expected.returns[0].cell_return)
            $fatal(1, "SERIALIZER_FEEDBACK at beat %0d", beat_index);
`endif
        if (observed.valid && (beat_index == 0 || observed.last) && !ready) begin
            altered = observed;
            altered.valid = 0;
            if (compare(altered, expected.offer[0]) != "MEM-09")
                $fatal(1, "Serializer eligible-edge mutation missed");
        end
        oracle.advance_stream(sample, expected);
        // Visibility is committed on this edge, after pre-edge comparison.
        if (head) oracle.slots[0][0] = '{BUFFERED, 0, 0, 0, HEAD};
        if (tail) oracle.slots[0][1] = '{BUFFERED, 0, 1, 1, TAIL};
        #1;
    endtask

    task automatic witness(int capture_offset);
        binding_t owner;
        @(negedge clk);
        reset_n = 0;
        capture_head = 0;
        capture_tail = 0;
        expected_eligible = 0;
        ready = 0;
        @(posedge clk);
        @(negedge clk);
        reset_n = 1;
        oracle = new(PROFILE, LATENCY);
        owner = '{1, 8'd0, 10'd0, 5'd2, metadata};
        oracle.ordered[0][0] = '{owner, 0, 0, 0};

        repeat (LATENCY) observe_edge(0, 0, 0, 0);
        observe_edge(1, capture_offset == -1, 0, 0);
        observe_edge(0, 0, 0, 1);
        observe_edge(0, 0, 0, 1);
        repeat (7) observe_edge(0, 0, 1, 1);
        observe_edge(0, capture_offset == 0, 1, 1);
        for (int edge_index = 1; edge_index <= capture_offset; edge_index++)
            observe_edge(0, capture_offset == edge_index, 0, 0);
        observe_edge(0, 0, 0, 1, 1);
        observe_edge(0, 0, 0, 1, 1);
        observe_edge(0, 0, 1, 1, 1);
        observe_edge(0, 0, 0, 0);
    endtask

    initial begin
        metadata = '{2'd1, 2'd0, 2'd3, 16'd65, 16'ha001, 2'd2, 1'b1};
        witness(-1);
        witness(0);
        witness(2);
        done = 1;
    end
endmodule
