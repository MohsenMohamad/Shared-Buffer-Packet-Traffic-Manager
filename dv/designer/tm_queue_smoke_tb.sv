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
        if ($bits(queue_metadata_t) != (PROFILE == tm_multi_fixed::SMALL ? 45 : 58) ||
            $bits(dut.publication) != (PROFILE == tm_multi_fixed::SMALL ? 52 : 71) ||
            $bits(dut.published) != $bits(dut.publication) ||
            $bits(dut.binding) != N_TX * $bits(dut.publication) ||
            $bits(dut.head) != N_Q * (PROFILE == tm_multi_fixed::SMALL ? 49 : 67) ||
            $bits(dut.dispatched) != N_TX * (PROFILE == tm_multi_fixed::SMALL ? 7 : 13))
            $fatal(1, "QUEUE_PORT_LAYOUT");
        uvm_config_db#(virtual tm_queue_smoke_if)::set(null, "*", "bus", bus);
        run_test("queue_smoke_test");
    end
endmodule
