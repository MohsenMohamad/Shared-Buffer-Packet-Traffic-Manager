module tm_scheduler_park_witness;
    import tm_multi_fixed::*;
    import tm_scheduler_pkg::*;
    import tm_scheduler_smoke_types::*;

    tm_scheduler_smoke_if bus();

    tm_scheduler #(.PROFILE(PROFILE)) dut (
        .clk(bus.clk), .rst_n(bus.pins.rst_n), .run_enable(bus.pins.run_enable),
        .queue_config(bus.pins.queue_config), .port_config(bus.pins.port_config),
        .tx_accept(bus.pins.accept), .publication(bus.pins.publication),
        .published(bus.events.published), .head(bus.state.heads), .active(bus.state.active),
        .depth(bus.state.depth), .dispatched(bus.events.dispatched), .binding(bus.events.binding),
        .select_head(bus.events.selection), .running(bus.state.running), .bind_window(bus.events.window),
        .cursor(bus.state.cursor), .visit_open(bus.state.visit_open), .deficit(bus.state.deficit),
        .queue_balance(bus.state.queue_balance), .port_balance(bus.state.port_balance),
        .slot_control(bus.events.controls), .slot_capture(bus.events.capture), .slots(bus.state.slots),
        .active_index(bus.state.active_index), .active_owner(bus.state.active_owner),
        .next_owner(bus.state.next_owner), .remaining(bus.state.remaining)
    );

    localparam int MAX_BEATS = (MAX_FRAME_BYTES + 7) / 8;
    localparam balance_t EXPECTED_TOKENS = balance_t'(MAX_BEATS + 2) << 16;
    queue_binding_t sampled_binding;
    bit sampled_window, sampled_pop;

    function automatic queue_publication_t frame(int q, int descriptor, int bytes);
        return '{1'b1, qid_t'(q), desc_id_t'(descriptor),
            '{rx_id_t'(0), 16'h4400, cell_id_t'(descriptor), cell_count_t'((bytes+63)/64),
              frame_length_t'(bytes), 2'b00, 1'b0}};
    endfunction

    task automatic edge_step(queue_publication_t publication = '0, bit accept = 0);
        @(negedge bus.clk);
        bus.pins.publication = publication;
        bus.pins.accept[0].beat = accept && bus.state.active_owner[0].present;
        bus.pins.accept[0].frame_final = bus.pins.accept[0].beat && bus.state.remaining[0] == 1;
        @(posedge bus.clk);
        sampled_binding = bus.events.binding[0];
        sampled_window = bus.events.window[0];
        sampled_pop = bus.events.dispatched[0].present;
        #1ns;
    endtask

    initial begin
        int peer;
        class_id_t expected_cursor;
        int cursor_errors;

        peer = $test$plusargs("neighbor") ? 2 : 3;
        expected_cursor = class_id_t'(peer + 1);
        cursor_errors = 0;

        $dumpfile("park-witness.vcd");
        $dumpvars(0, tm_scheduler_park_witness);
        bus.pins = '0;
        foreach (bus.pins.queue_config[q])
            bus.pins.queue_config[q].quantum = quantum_t'(MAX_FRAME_BYTES);
        bus.pins.queue_config[0] = '{quantum_t'(MAX_QUANTUM), '{1'b1, 20'h10000, 16'(MAX_FRAME_BYTES)}};
        repeat (2) edge_step();
        bus.pins.rst_n = 1;
        edge_step();
        bus.pins.run_enable = 1;
        edge_step();

        edge_step(frame(0, 0, MAX_FRAME_BYTES));
        edge_step(frame(0, 1, MAX_FRAME_BYTES));
        edge_step(frame(peer, 2, 60));
        repeat (MAX_BEATS) edge_step('0, 1);
        if (!bus.state.visit_open[0] || bus.state.cursor[0] != expected_cursor ||
            bus.state.queue_balance[0] != EXPECTED_TOKENS ||
            bus.state.heads[0].metadata.length != 16'(MAX_FRAME_BYTES) ||
            bus.state.active != N_Q'(1))
            $fatal(1, "PARK_WITNESS_SETUP");
        $display("PARK_WITNESS blocked head=%0d tokens=%0d initial cursor=%0d",
                 bus.state.heads[0].metadata.length, bus.state.queue_balance[0] >> 16, bus.state.cursor[0]);
`ifdef TM_SCHEDULER_PARK_ASSERTIONS
        if ($test$plusargs("force_without_current"))
            force dut.scheduler.g_egress[0].visits.new_park = 1'b1;
`endif
        repeat (3) begin
            edge_step();
            if (!sampled_window || sampled_pop || sampled_binding.present)
                $fatal(1, "PARK_WITNESS_WINDOW");
            if (bus.state.cursor[0] != expected_cursor)
                cursor_errors++;
            $display("PARK_WITNESS blocked cursor expected=%0d actual=%0d pop=%0d",
                     expected_cursor, bus.state.cursor[0], sampled_pop);
        end

        repeat (8) edge_step('0, 1);
        while (bus.state.queue_balance[0] < (balance_t'(MAX_FRAME_BYTES-1) << 16))
            edge_step();
        edge_step(frame(1, 3, 60));
        if (sampled_binding.present || bus.state.active != N_Q'(3))
            $fatal(1, "PARK_WITNESS_COMPETITION_SETUP");
        edge_step();
        if (!sampled_binding.present || !sampled_pop)
            $fatal(1, "PARK_WITNESS_COMPETING_DISPATCH");
        $display("PARK_WITNESS competing heads class 0 and 1, expected first=0 actual first=%0d", sampled_binding.qid);
        if (cursor_errors != 0 || sampled_binding.qid != qid_t'(0))
            $fatal(1, "PARK_WITNESS_REPARK: drift=%0d first=%0d", cursor_errors, sampled_binding.qid);
        repeat (MAX_BEATS-16) edge_step('0, 1);
        edge_step();
        if (!sampled_binding.present || sampled_binding.qid != qid_t'(1))
            $fatal(1, "PARK_WITNESS_SECOND_BINDING");
        repeat (MAX_BEATS+8) edge_step('0, 1);
        if (bus.state.active != '0 || bus.state.active_owner[0].present || bus.state.next_owner[0].present)
            $fatal(1, "PARK_WITNESS_DRAIN");
        $display("PARK_WITNESS_COMPLETE peer=%0d binding_order=0,1", peer);
        $finish;
    end
endmodule
