module tm_scheduler_smoke_tb;
    import uvm_pkg::*;
    import tm_scheduler_smoke_types::*;
    import tm_scheduler_smoke_pkg::*;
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

    for (genvar e = 0; e < N_TX; e++) begin : g_drr_observation
        assign bus.state.current_valid[e] = dut.scheduler.g_egress[e].visits.current_valid;
        assign bus.events.new_park[e] = dut.scheduler.g_egress[e].visits.new_park;
    end

    initial begin
        uvm_config_db#(virtual tm_scheduler_smoke_if)::set(null, "*", "bus", bus);
        run_test("scheduler_smoke_test");
    end
endmodule
