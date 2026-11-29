module tm_queue_smoke_tb;
    import uvm_pkg::*;
    import tm_queue_smoke_types::*;
    import tm_queue_smoke_pkg::*;

    tm_queue_smoke_if bus();

    tm_queues #(.PROFILE(PROFILE)) dut (
        .clk(bus.clk), .rst_n(bus.pins.rst_n),
        .publication(bus.pins.publication), .select_head(bus.pins.select_head),
        .published(bus.published), .dispatched(bus.dispatched), .binding(bus.binding),
        .head(bus.heads), .active(bus.active), .depth(bus.depth)
    );

    initial begin
        uvm_config_db#(virtual tm_queue_smoke_if)::set(null, "*", "bus", bus);
        run_test("queue_smoke_test");
    end
endmodule
