package memory_tx_bench_pkg;
    import memory_tx_model_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    `include "memory_tx_scoreboard.svh"
    `include "memory_tx_sequence.svh"

    class memory_tx_monitor extends uvm_monitor;
        virtual memory_tx_bus bus;
        sample_channel_t channel;
        uvm_analysis_port #(observation_t) observed;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            observed = new("observed", this);
        endfunction

        virtual task run_phase(uvm_phase phase);
            observation_t observation;
            int edge_id = 0;
            forever begin
                @(posedge bus.clk);
                observation = '0;
                observation.edge_id = edge_id++;
                observation.channel = channel;
                case (channel)
                    CALLER: observation.pins.caller = bus.caller;
                    MEMORY: observation.pins.memory = bus.memory;
                    STREAM: observation.pins.stream = bus.stream;
                endcase
                #2;
                case (channel)
                    MEMORY: observation.pins.memory.cursor_after = bus.memory.cursor_after;
                    STREAM: begin
                        observation.pins.stream.active_after = bus.stream.active_after;
                        observation.pins.stream.next_after = bus.stream.next_after;
                        observation.pins.stream.remaining_after = bus.stream.remaining_after;
                    end
                    default: ;
                endcase
                observed.write(observation);
            end
        endtask
    endclass

    class memory_tx_test extends uvm_test;
        `uvm_component_utils(memory_tx_test)
        virtual memory_tx_bus bus;
        memory_tx_driver driver;
        memory_tx_monitor monitors[3];
        uvm_sequencer #(memory_tx_item) sequencer;
        memory_tx_scoreboard scoreboard;
        int profile, latency;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        virtual function void build_phase(uvm_phase phase);
            if (!uvm_config_db#(virtual memory_tx_bus)::get(this, "", "bus", bus) ||
                !uvm_config_db#(int)::get(this, "", "profile", profile) ||
                !uvm_config_db#(int)::get(this, "", "latency", latency))
                `uvm_fatal("CONFIG", "Memory/TX bench configuration missing")
            driver = new("driver", this);
            driver.bus = bus;
            sequencer = new("sequencer", this);
            scoreboard = new("scoreboard", this);
            scoreboard.model = new(profile, latency);
            foreach (monitors[index]) begin
                monitors[index] = new($sformatf("monitor_%d", index), this);
                monitors[index].channel = sample_channel_t'(index);
                monitors[index].bus = bus;
            end
        endfunction

        virtual function void connect_phase(uvm_phase phase);
            driver.seq_item_port.connect(sequencer.seq_item_export);
            foreach (monitors[index]) monitors[index].observed.connect(scoreboard.analysis_export);
        endfunction

        task automatic batches();
            int edge_id = 0;
            forever begin
                @(posedge bus.clk);
                #3;
                scoreboard.seal(edge_id++);
            end
        endtask

        task automatic resets();
            forever begin
                @(negedge bus.reset_n);
                scoreboard.reset_assertion();
                #2;
                scoreboard.require(!bus.memory.issue.present && !bus.memory.capture.present &&
                    !bus.memory.write_cell.present && bus.stream.offer == '0 &&
                    bus.stream.return_count == '0, "ASYNC_RESET_GATE");
            end
        endtask

        task automatic eligibility();
            tx_edge_t preedge;
            expectation_t expected;
            forever begin
                @(negedge bus.clk);
                #3;
                preedge = '0;
                preedge.caller = bus.caller;
                expected = scoreboard.model.predict(preedge);
                for (int port_id = 0; port_id < MAX_PORTS; port_id++)
                    bus.expected_eligible[port_id] = expected.offer[port_id].valid;
            end
        endtask

        task automatic run_sequence(int unsigned seed, bit directed = 0);
            memory_tx_sequence stimulus;
            stimulus = new();
            stimulus.bus = bus;
            stimulus.seed = seed;
            stimulus.directed = directed;
            stimulus.ports = scoreboard.model.ports;
            stimulus.capacity = scoreboard.model.cells;
            stimulus.max_length = scoreboard.model.max_length;
            stimulus.latency = latency;
            scoreboard.finished = 0;
            stimulus.start(sequencer);
            begin
                string detector;
                detector = scoreboard.completion_check(scoreboard.finished, scoreboard.model.drained());
                scoreboard.require(detector == "", detector);
            end
            scoreboard.require(directed || stimulus.active_edges >= 4096, "SHORT_SEED");
            $display("MEMORY_TX_DRAINED seed=%0d active_edges=%0d", seed, stimulus.active_edges);
        endtask

        task automatic record_seed(int unsigned seed, string path, bit directed = 0);
            scoreboard.output_file = $fopen(path, "w");
            scoreboard.require(scoreboard.output_file != 0, "TRACE_OPEN");
            run_sequence(seed, directed);
            $fclose(scoreboard.output_file);
            scoreboard.output_file = 0;
        endtask

        virtual task run_phase(uvm_phase phase);
            int unsigned seeds[8] = '{17, 31, 53, 71, 97, 131, 193, 257};
            string trace, replay;
            bit smoke;
            phase.raise_objection(this);
            fork
                batches();
                resets();
                eligibility();
                begin
                    #2500000;
                    `uvm_fatal("SHUTDOWN_WATCHDOG", "Campaign did not finish by deadline")
                end
            join_none
            if (!$value$plusargs("TX_TRACE=%s", trace)) `uvm_fatal("CONFIG", "Trace path missing")
            smoke = $test$plusargs("TX_SMOKE");
            if ($value$plusargs("TX_REPLAY=%s", replay)) begin
                scoreboard.replay_file = $fopen(replay, "r");
                scoreboard.require(scoreboard.replay_file != 0, "REPLAY_OPEN");
                record_seed(17, trace);
                void'($fgetc(scoreboard.replay_file));
                scoreboard.require($fgetc(scoreboard.replay_file) == -1, "REPLAY_TAIL");
                $fclose(scoreboard.replay_file);
                scoreboard.replay_file = 0;
                $display("MEMORY_TX_REPLAY_PASS");
            end else if ($test$plusargs("TX_SEED17")) begin
                record_seed(17, trace);
                $display("MEMORY_TX_SEED17_PASS");
            end else begin
                record_seed(0, trace, 1);
                if (!smoke) begin
                    foreach (seeds[index])
                        record_seed(seeds[index], $sformatf("%s.%0d", trace, seeds[index]));
                    scoreboard.finish_faults();
                    scoreboard.finish_coverage();
                end
                if (smoke) $display("MEMORY_TX_SMOKE_PASS");
                else $display("MEMORY_TX_CAMPAIGN_PASS");
            end
            scoreboard.require(bus.serializer_done, "SERIALIZER_WITNESSES");
            phase.drop_objection(this);
        endtask
    endclass
endpackage

module memory_tx_bench;
    import uvm_pkg::*;
    import memory_tx_bench_pkg::*;
    parameter int PROFILE = 0;
    parameter int LATENCY = 1;
    bit clk = 1;
    always #5 clk = !clk;
    memory_tx_bus bus(clk);
    memory_tx_fixture #(.PORTS(PROFILE == 0 ? 4 : 2), .LATENCY(LATENCY)) fixture(bus);

    memory_tx_serializer_witness #(.PROFILE(PROFILE), .LATENCY(LATENCY))
        handoff(clk, bus.serializer_done);

    for (genvar port_id = 0; port_id < 4; port_id++) begin : presentation
        first_eligible: assert property (@(posedge clk) disable iff (!bus.reset_n)
            bus.expected_eligible[port_id] |-> bus.stream.offer[port_id].valid)
            else $error("MEM-09: missing first eligible offer on port %0d", port_id);
    end

    initial begin
        if (PROFILE < 0 || PROFILE > 1 || LATENCY < 1 || LATENCY > 2)
            $fatal(1, "Unsupported memory/TX profile or latency");
        uvm_config_db#(virtual memory_tx_bus)::set(null, "*", "bus", bus);
        uvm_config_db#(int)::set(null, "*", "profile", PROFILE);
        uvm_config_db#(int)::set(null, "*", "latency", LATENCY);
        run_test("memory_tx_test");
    end
endmodule
