package memory_tx_bench_pkg;
    import memory_tx_model_pkg::*;
    import memory_tx_observation_pkg::*;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    `include "memory_tx_coverage.svh"
    `include "memory_tx_scoreboard.svh"
    `include "memory_tx_agents.svh"
    `include "memory_tx_sequence.svh"
    `include "memory_tx_pooled_sequence.svh"
    `include "memory_tx_random.svh"
    `include "memory_tx_service.svh"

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
                    CALLER: begin
                        observation.pins.caller = bus.caller;
                        observation.upstream.arrivals = bus.arrivals;
                        observation.upstream.service_staged = bus.service_staged;
                        observation.upstream.publication = bus.publication;
                        observation.upstream.valid_bytes = bus.write_valid_bytes == 0 &&
                            bus.memory.write_cell.present ? 7'd64 : bus.write_valid_bytes;
                        observation.upstream.planted = bus.write_fault;
                        observation.pins.memory.write_cell = bus.caller.reset_n &&
                            bus.caller.running && bus.caller.initialized ?
                            (bus.pool_pins.connected ? bus.allocated_cell : bus.write_cell) : '0;
                    end
                    MEMORY: begin
                        observation.pins.memory = bus.memory;
                        observation.slots = bus.physical_slots;
                        observation.memory_pins = bus.physical_memory;
                        observation.frame_pins = bus.physical_frames;
                        observation.pool_pins = bus.pool_pins;
                        observation.upstream.ram_write = bus.ram_write;
                        if (!observation.upstream.ram_write.enable)
                            observation.upstream.ram_write = '0;
                    end
                    STREAM: observation.pins.stream = bus.stream;
                endcase
                #2;
                case (channel)
                    MEMORY: begin
                        observation.pins.memory.cursor_after = bus.memory.cursor_after;
                        observation.memory_pins.settled_link = bus.settled_link;
                        observation.pool_pins.after_edge = bus.pool_pins.before_edge;
                        foreach (observation.slots[lane, slot])
                            observation.slots[lane][slot].after_edge =
                                bus.physical_slots[lane][slot].before_edge;
                        foreach (observation.frame_pins[lane]) begin
                            observation.frame_pins[lane].active_after =
                                bus.physical_frames[lane].active_before;
                            for (int slot = 0; slot < 2; slot++) begin
                                observation.frame_pins[lane].slots[slot].after_edge =
                                    bus.physical_frames[lane].slots[slot].before_edge;
                                observation.frame_pins[lane].slots[slot].beats_after =
                                    bus.physical_frames[lane].slots[slot].beats_before;
                            end
                        end
                    end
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

    class memory_tx_env extends uvm_env;
        `uvm_component_utils(memory_tx_env)
        memory_tx_config cfg;
        virtual memory_tx_bus bus;
        memory_tx_producer_driver producer;
        memory_tx_sink_driver sink;
        memory_tx_reset_driver reset_driver;
        memory_tx_ram_driver ram_driver;
        memory_tx_monitor monitors[3];
        memory_tx_virtual_sequencer coordinator;
        memory_tx_scoreboard scoreboard;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        virtual function void build_phase(uvm_phase phase);
            if (!uvm_config_db#(memory_tx_config)::get(this, "", "configuration", cfg))
                `uvm_fatal("CONFIG", "Memory/TX environment configuration missing")
            bus = cfg.bus;
            coordinator = new("coordinator", this);
            if (cfg.producer_role == UVM_ACTIVE) begin
                producer = new("producer", this);
                producer.bus = bus;
                coordinator.producer = new("producer_sequencer", this);
            end
            if (cfg.sink_role == UVM_ACTIVE) begin
                sink = new("sink", this);
                sink.bus = bus;
                coordinator.sink = new("sink_sequencer", this);
            end
            if (cfg.reset_role == UVM_ACTIVE) begin
                reset_driver = new("reset_driver", this);
                reset_driver.bus = bus;
                coordinator.reset_agent = new("reset_sequencer", this);
            end
            if (cfg.ram_role == UVM_ACTIVE) begin
                ram_driver = new("ram_driver", this);
                ram_driver.bus = bus;
                coordinator.ram = new("ram_sequencer", this);
            end
            scoreboard = new("scoreboard", this);
            scoreboard.model = new(cfg.profile, cfg.latency);
            scoreboard.workload = cfg.workload;
            scoreboard.fault_enabled = cfg.workload == DIRECTED;
            scoreboard.production = cfg.production;
            scoreboard.stage = cfg.stage;
            foreach (monitors[index]) begin
                monitors[index] = new($sformatf("monitor_%0d", index), this);
                monitors[index].channel = sample_channel_t'(index);
                monitors[index].bus = bus;
            end
        endfunction

        virtual function void connect_phase(uvm_phase phase);
            if (producer != null) producer.seq_item_port.connect(coordinator.producer.seq_item_export);
            if (sink != null) sink.seq_item_port.connect(coordinator.sink.seq_item_export);
            if (reset_driver != null)
                reset_driver.seq_item_port.connect(coordinator.reset_agent.seq_item_export);
            if (ram_driver != null)
                ram_driver.seq_item_port.connect(coordinator.ram.seq_item_export);
            foreach (monitors[index]) monitors[index].observed.connect(scoreboard.analysis_export);
        endfunction

        virtual task run_phase(uvm_phase phase);
            fork
                batches();
                resets();
                eligibility();
            join
        endtask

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
                if (cfg.production)
                    scoreboard.check_async_slots(bus.physical_slots);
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
                if (cfg.production && bus.caller.reset_n && bus.caller.initialized &&
                    bus.caller.running) begin
                    if (bus.memory.capture.present !== expected.capture.present) begin
                        if (!scoreboard.qualify_rtl_fault("CAPTURE_EDGE"))
                            scoreboard.require(0, "CAPTURE_EDGE");
                    end
                    if (bus.memory.issue.present && !expected.requesters[bus.memory.issue.egress_id]) begin
                        if (!scoreboard.qualify_rtl_fault("ISSUE_CREDIT"))
                            scoreboard.require(0, "ISSUE_CREDIT");
                    end
                end
            end
        endtask

    endclass

    class memory_tx_test extends uvm_test;
        `uvm_component_utils(memory_tx_test)
        memory_tx_config cfg;
        memory_tx_env env;
        int seed, simulator_seed;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        virtual function workload_t selected_workload();
            return DIRECTED;
        endfunction

        virtual function void build_phase(uvm_phase phase);
            cfg = new();
            if (!uvm_config_db#(virtual memory_tx_bus)::get(this, "", "bus", cfg.bus) ||
                !uvm_config_db#(int)::get(this, "", "profile", cfg.profile) ||
                !uvm_config_db#(int)::get(this, "", "latency", cfg.latency))
                `uvm_fatal("CONFIG", "Memory/TX bench configuration missing")
            void'(uvm_config_db#(uvm_active_passive_enum)::get(this, "", "ram_role", cfg.ram_role));
            void'(uvm_config_db#(bit)::get(this, "", "production", cfg.production));
            void'(uvm_config_db#(int)::get(this, "", "stage", cfg.stage));
            cfg.workload = selected_workload();
            uvm_config_db#(memory_tx_config)::set(this, "env", "configuration", cfg);
            env = memory_tx_env::type_id::create("env", this);
        endfunction

        task automatic run_sequence(int unsigned run_seed, write_fault_t fault,
                                    output int unsigned fingerprint);
            memory_tx_sequence stimulus;
            memory_tx_random_sequence continuous;
            string detector, service_mode;
            fingerprint = 0;
            if ($value$plusargs("TX_SERVICE=%s", service_mode)) begin
                memory_tx_service_sequence service;
                if (service_mode == "balanced") begin
                    memory_tx_balanced_sequence balanced;
                    balanced = new();
                    service = balanced;
                end else service = new();
                service.workload = MIXED;
                service.service_mode = service_mode;
                continuous = service;
                stimulus = service;
                env.scoreboard.service_measure = 1;
                env.scoreboard.service_mode = service_mode;
            end else if (cfg.stage == 3) begin
                memory_tx_pooled_sequence pooled;
                pooled = new();
                stimulus = pooled;
                env.scoreboard.fault_enabled = 0;
            end else if (cfg.workload == DIRECTED) stimulus = new();
            else begin
                continuous = new();
                continuous.workload = cfg.workload;
                continuous.fault = fault;
                stimulus = continuous;
            end
            stimulus.bus = cfg.bus;
            stimulus.seed = run_seed;
            stimulus.directed = cfg.workload == DIRECTED;
            stimulus.ports = env.scoreboard.model.ports;
            stimulus.capacity = env.scoreboard.model.cells;
            stimulus.max_length = env.scoreboard.model.max_length;
            stimulus.latency = cfg.latency;
            stimulus.stage = cfg.stage;
            stimulus.length_sweep = $test$plusargs("TX_LENGTH_SWEEP");
            void'($value$plusargs("TX_PLANT_WITNESS=%s", stimulus.plant_witness));
            stimulus.plant_neighbor = $test$plusargs("TX_PLANT_NEIGHBOR");
            if (stimulus.length_sweep || stimulus.plant_witness != "" || $test$plusargs("TX_LEGAL_DIRECTED"))
                env.scoreboard.fault_enabled = 0;
            if (cfg.production) stimulus.minimum_edges = 8192;
            if ($test$plusargs("TX_COMPOSED_STRESS")) stimulus.minimum_edges = 65536;
            env.scoreboard.expected_write_fault = fault;
            stimulus.start(env.coordinator);
            detector = env.scoreboard.completion_check(env.scoreboard.finished,
                                                       env.scoreboard.model.drained());
            env.scoreboard.require(detector == "", detector);
            env.scoreboard.require(stimulus.directed ||
                stimulus.active_edges >= stimulus.minimum_edges, "SHORT_SEED");
            if (stimulus.length_sweep) begin
                env.scoreboard.require(env.scoreboard.model.completed_frames ==
                    32'(stimulus.max_length - 59), "LENGTH_SWEEP_COUNT");
                $display("MEMORY_TX_LENGTH_SWEEP frames=%0d", env.scoreboard.model.completed_frames);
            end
            if (env.scoreboard.service_measure) env.scoreboard.finish_service();
            if (continuous != null) fingerprint = continuous.fingerprint;
            $display("MEMORY_TX_DRAINED seed=%0d active_edges=%0d", run_seed, stimulus.active_edges);
        endtask

        function automatic void close_coverage(string index_path);
            int index_file, vector_file, status, kind, run_seed, size, legacy_size, records, seeds;
            int counts[6];
            int unsigned fingerprint, fingerprints[6][20];
            string vector_path;
            directed_bins_t frozen, legacy_union, seen_legacy;
            random_bins_t random_union, seen_random, required_random;
            bit [389:0] covered_seeds[6];
            seeds = cfg.production ? 20 : 8;
            index_file = $fopen(index_path, "r");
            env.scoreboard.require(index_file != 0, "COVERAGE_INDEX");
            while ($fgets(vector_path, index_file) != 0) begin
                if (vector_path.len() == 0) break;
                if (vector_path[vector_path.len()-1] == 8'h0a)
                    vector_path = vector_path.substr(0, vector_path.len()-2);
                vector_file = $fopen(vector_path, "r");
                env.scoreboard.require(vector_file != 0, "COVERAGE_RECORD");
                status = $fscanf(vector_file, "%d %d %d %h %h %h", kind, run_seed, size,
                                 seen_legacy, seen_random, fingerprint);
                env.scoreboard.require(status == 6 && kind inside {[0:5]} &&
                                       run_seed inside {[0:389]}, "COVERAGE_RECORD");
                if (kind != 0) begin
                    env.scoreboard.require(run_seed inside {17,31,53,71,97,131,193,257} ||
                        (cfg.production && run_seed inside
                         {263,269,277,281,293,307,317,331,347,359,373,389}), "COVERAGE_SEED");
                    env.scoreboard.require(!covered_seeds[kind][run_seed],
                                           "DUPLICATE_COVERAGE_SEED");
                    covered_seeds[kind][run_seed] = 1;
                    env.scoreboard.require(counts[kind] < seeds, "COVERAGE_WORKLOAD_COUNT");
                    for (int index = 0; index < counts[kind]; index++)
                        env.scoreboard.require(fingerprints[kind][index] != fingerprint,
                                               "STIMULUS_DIVERSITY");
                    fingerprints[kind][counts[kind]] = fingerprint;
                    random_union |= seen_random;
                end else frozen = seen_legacy;
                counts[kind]++;
                legacy_size = size;
                legacy_union |= seen_legacy;
                records++;
                $fclose(vector_file);
            end
            $fclose(index_file);
            env.scoreboard.require(records == 1 + 5*seeds && counts[0] == 1, "COVERAGE_RECORD_COUNT");
            for (int index = 1; index <= 5; index++)
                env.scoreboard.require(counts[index] == seeds, "COVERAGE_WORKLOAD_COUNT");
            required_random = memory_tx_random_coverage::required(env.scoreboard.model.ports);
            $display("TX_CLOSURE directed=%0d/%0d combined=%0d/%0d random=%0d/%0d missing_random=%h",
                $countones(frozen), legacy_size, $countones(legacy_union), legacy_size,
                $countones(random_union & required_random), $countones(required_random),
                required_random & ~random_union);
            env.scoreboard.require($countones(legacy_union) == legacy_size, "FROZEN_COMBINED_COVERAGE");
            env.scoreboard.require((random_union & required_random) == required_random,
                                   "RANDOM_ONLY_COVERAGE");
            if (cfg.production) $display("MEMORY_TX_CANDIDATE_PASS");
            else $display("MEMORY_TX_PREPARATION_PASS");
        endfunction

        task automatic capability_probe();
            memory_tx_frame_choices sample;
            sample = new();
            sample.minimum = 129;
            sample.maximum = 184;
            sample.srandom($urandom());
            env.scoreboard.require((sample.randomize() with {length == 129; mark == 1;}) == 1,
                                   "RANDOM_CAPABILITY_POSITIVE");
            env.scoreboard.require(sample.length == 129 &&
                                   sample.original_ecn inside {1, 2} && sample.mark,
                                   "RANDOM_CAPABILITY_VALUE");
            env.scoreboard.require((sample.randomize() with {length == 60;}) == 0,
                                   "RANDOM_CAPABILITY_NEGATIVE");
            $display("MEMORY_TX_RANDOM_CAPABILITY_PASS");
        endtask

        virtual task run_phase(uvm_phase phase);
            directed_bins_t legacy;
            string trace, replay, coverage_path, closure, commits;
            int coverage_file, legacy_count, fault_select;
            int unsigned fingerprint;
            phase.raise_objection(this);
            fork
                begin
                    #2500000;
                    `uvm_fatal("SHUTDOWN_WATCHDOG", "Campaign did not finish by deadline")
                end
            join_none
            if ($value$plusargs("TX_CLOSURE=%s", closure)) close_coverage(closure);
            else if ($test$plusargs("TX_CAPABILITY")) capability_probe();
            else begin
                env.scoreboard.require($value$plusargs("TX_TRACE=%s", trace), "TRACE_PATH");
                env.scoreboard.require($value$plusargs("TX_BINS=%s", coverage_path), "COVERAGE_PATH");
                if (cfg.workload != DIRECTED || cfg.stage == 3) begin
                    env.scoreboard.require($value$plusargs("TX_SEED=%d", seed) &&
                        $value$plusargs("verilator+seed+%d", simulator_seed) &&
                        simulator_seed == seed, "SIMULATOR_SEED");
                end
                env.scoreboard.output_file = $fopen(trace, "w");
                env.scoreboard.require(env.scoreboard.output_file != 0, "TRACE_OPEN");
                if (cfg.production) begin
                    env.scoreboard.require($value$plusargs("TX_COMMITS=%s", commits), "COMMIT_TRACE_PATH");
                    env.scoreboard.commits_file = $fopen(commits, "w");
                    env.scoreboard.require(env.scoreboard.commits_file != 0, "COMMIT_TRACE_OPEN");
                end
                if ($value$plusargs("TX_REPLAY=%s", replay)) begin
                    env.scoreboard.replay_file = $fopen(replay, "r");
                    env.scoreboard.require(env.scoreboard.replay_file != 0, "REPLAY_OPEN");
                end
                void'($value$plusargs("TX_WRITE_FAULT=%d", fault_select));
                run_sequence(seed, write_fault_t'(fault_select), fingerprint);
                if (cfg.production) begin
                    env.scoreboard.require(env.scoreboard.checked_slot_edges > 0, "NO_PHYSICAL_CHECKS");
                    $fclose(env.scoreboard.commits_file);
                    $display("MEMORY_TX_PHYSICAL_PASS slot_edges=%0d", env.scoreboard.checked_slot_edges);
                end
                $fclose(env.scoreboard.output_file);
                env.scoreboard.output_file = 0;
                if (cfg.stage == 3) begin
                    env.scoreboard.finish_pool();
                end else if ($test$plusargs("TX_LENGTH_SWEEP") || $test$plusargs("TX_PLANT_WITNESS=")) begin
                    env.scoreboard.require(cfg.workload == DIRECTED, "LENGTH_SWEEP_CONFIG");
                end else if (cfg.workload == DIRECTED) begin
                    if (!$test$plusargs("TX_LEGAL_DIRECTED")) env.scoreboard.finish_faults();
                    env.scoreboard.finish_directed();
                end else env.scoreboard.random_coverage.report(cfg.workload, seed);
                if ($test$plusargs("TX_WRITE_NEIGHBOR"))
                    env.scoreboard.require(env.scoreboard.random_coverage.hits[5],
                                           "NEXT_EDGE_REUSE_NEIGHBOR");
                if (env.scoreboard.replay_file != 0) begin
                    void'($fgetc(env.scoreboard.replay_file));
                    env.scoreboard.require($fgetc(env.scoreboard.replay_file) == -1, "REPLAY_TAIL");
                    $fclose(env.scoreboard.replay_file);
                    env.scoreboard.replay_file = 0;
                end
                legacy = env.scoreboard.legacy_bins(legacy_count);
                coverage_file = $fopen(coverage_path, "w");
                env.scoreboard.require(coverage_file != 0, "COVERAGE_OPEN");
                $fdisplay(coverage_file, "%0d %0d %0d %h %h %h", cfg.workload, seed, legacy_count,
                          legacy, env.scoreboard.random_coverage.hits, fingerprint);
                $fclose(coverage_file);
                // Short focused sequences can drain before the independent
                // serializer witnesses finish. The shutdown watchdog bounds both.
                wait (cfg.bus.serializer_done);
                $display("MEMORY_TX_SCENARIO_PASS");
            end
            phase.drop_objection(this);
        endtask
    endclass

    `define MEMORY_TX_WORKLOAD_TEST(name, kind) \
        class name extends memory_tx_test; \
            `uvm_component_utils(name) \
            function new(string test_name, uvm_component parent); \
                super.new(test_name, parent); \
            endfunction \
            virtual function workload_t selected_workload(); \
                return kind; \
            endfunction \
        endclass

    `MEMORY_TX_WORKLOAD_TEST(memory_tx_mixed_test, MIXED)
    `MEMORY_TX_WORKLOAD_TEST(memory_tx_saturated_test, SATURATED)
    `MEMORY_TX_WORKLOAD_TEST(memory_tx_single_egress_test, SINGLE_EGRESS)
    `MEMORY_TX_WORKLOAD_TEST(memory_tx_sparse_test, SPARSE)
    `MEMORY_TX_WORKLOAD_TEST(memory_tx_reset_test, RESET_FOCUSED)
    `undef MEMORY_TX_WORKLOAD_TEST
endpackage

module memory_tx_bench;
    import uvm_pkg::*;
    import memory_tx_bench_pkg::*;
    parameter int PROFILE = 0;
    parameter int LATENCY = 1;
    parameter int STAGE = 1;
    localparam bit RAM_ACTIVE = STAGE == 1;
    bit clk = 1;
    always #5 clk = !clk;
    memory_tx_bus bus(clk);
`ifdef MEMORY_TX_PRODUCTION
    memory_tx_candidate_adapter #(.PROFILE(PROFILE), .MEM_RD_LATENCY(LATENCY),
        .STAGE(STAGE)) candidate(bus);
`else
    memory_tx_fixture #(.PORTS(PROFILE == 0 ? 4 : 2), .LATENCY(LATENCY)) fixture(bus);
    memory_tx_write_adapter #(.PORTS(PROFILE == 0 ? 4 : 2)) write_adapter(bus);
`endif

    always @(posedge clk) begin
        bus.sampled <= '{caller: bus.caller, memory: bus.memory, stream: bus.stream};
        bus.sampled_pool <= bus.pool_pins;
    end
    if (RAM_ACTIVE) begin : substitute
        memory_tx_ram_agent #(.LATENCY(LATENCY)) ram(bus);
    end

    memory_tx_serializer_witness #(.PROFILE(PROFILE), .LATENCY(LATENCY))
        handoff(clk, bus.serializer_done);

    for (genvar port_id = 0; port_id < 4; port_id++) begin : presentation
        first_eligible: assert property (@(posedge clk) disable iff (!bus.reset_n)
            bus.expected_eligible[port_id] |-> bus.stream.offer[port_id].valid)
            else begin
                string detector;
                if ($value$plusargs("TX_PLANT_DETECTOR=%s", detector) && detector == "MEM-09") begin
                    $display("MEMORY_TX_RTL_MUTATION_PASS detector=MEM-09 port=%0d", port_id);
                    $finish;
                end else $error("MEM-09: missing first eligible offer on port %0d", port_id);
            end
    end

    initial begin
        if (PROFILE < 0 || PROFILE > 1 || LATENCY < 1 || LATENCY > 2)
            $fatal(1, "Unsupported memory/TX profile or latency");
        uvm_config_db#(virtual memory_tx_bus)::set(null, "*", "bus", bus);
        uvm_config_db#(int)::set(null, "*", "profile", PROFILE);
        uvm_config_db#(int)::set(null, "*", "latency", LATENCY);
`ifdef MEMORY_TX_PRODUCTION
        uvm_config_db#(bit)::set(null, "*", "production", 1);
        uvm_config_db#(int)::set(null, "*", "stage", STAGE);
`endif
        uvm_config_db#(uvm_active_passive_enum)::set(null, "*", "ram_role",
            RAM_ACTIVE ? UVM_ACTIVE : UVM_PASSIVE);
        if ($test$plusargs("UVM_TESTNAME")) run_test();
        else run_test("memory_tx_test");
    end
endmodule
