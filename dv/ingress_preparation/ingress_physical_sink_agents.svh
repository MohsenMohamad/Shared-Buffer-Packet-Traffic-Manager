    class physical_sink_config extends uvm_object;
        `uvm_object_utils(physical_sink_config)
        virtual ingress_physical_sink_if signals;
        uvm_active_passive_enum mode;
        int ports;

        function new(string name = "physical_sink_config");
            super.new(name);
        endfunction
    endclass

    class physical_sink_step extends uvm_sequence_item;
        `uvm_object_utils(physical_sink_step)
        bit [PORTS-1:0] ready;

        function new(string name = "physical_sink_step");
            super.new(name);
        endfunction
    endclass

    class physical_sink_sample extends uvm_sequence_item;
        `uvm_object_utils(physical_sink_sample)
        typedef struct packed {
            bit reset_n;
            bit [PORTS-1:0] ready;
            ingress_e2e_pkg::egress_offer_t [PORTS-1:0] offered;
        } sample_t;
        sample_t pins;

        function new(string name = "physical_sink_sample");
            super.new(name);
        endfunction
    endclass

    class physical_sink_driver extends uvm_driver #(physical_sink_step);
        `uvm_component_utils(physical_sink_driver)
        physical_sink_config cfg;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            forever begin
                seq_item_port.get_next_item(req);
                if ((int'(req.ready) >> cfg.ports) != 0)
                    `uvm_fatal("SINK_PORTS", "Ready asserted for an absent egress")
                cfg.signals.agent_ready = req.ready;
                seq_item_port.item_done();
            end
        endtask
    endclass

    class physical_sink_monitor extends uvm_monitor;
        `uvm_component_utils(physical_sink_monitor)
        physical_sink_config cfg;
        uvm_analysis_port #(physical_sink_sample) samples;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            samples = new("samples", this);
        endfunction

        task run_phase(uvm_phase phase);
            forever begin
                physical_sink_sample observed;
                @(posedge cfg.signals.clk or negedge cfg.signals.reset_n);
                // On asynchronous assertion sample after the combinational
                // reset gate has settled, before the next clock edge.
                if (!cfg.signals.reset_n)
                    #1ps;
                observed = new;
                observed.pins = '{cfg.signals.reset_n, cfg.signals.ready, cfg.signals.offered};
                samples.write(observed);
            end
        endtask
    endclass

    class physical_sink_agent extends uvm_agent;
        `uvm_component_utils(physical_sink_agent)
        physical_sink_config cfg;
        physical_sink_monitor monitor;
        physical_sink_driver driver;
        uvm_sequencer #(physical_sink_step) sequencer;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db #(physical_sink_config)::get(this, "", "cfg", cfg) ||
                cfg.signals == null || !(cfg.ports inside {2, 4}))
                `uvm_fatal("SINK_CONFIG", "Supply the physical egress interface and geometry")
            is_active = cfg.mode;
            monitor = physical_sink_monitor::type_id::create("monitor", this);
            monitor.cfg = cfg;
            if (get_is_active() == UVM_ACTIVE) begin
                sequencer = new("sequencer", this);
                driver = physical_sink_driver::type_id::create("driver", this);
                driver.cfg = cfg;
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            if (driver != null)
                driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass

    class physical_sink_schedule extends uvm_sequence #(physical_sink_step);
        bit [PORTS-1:0] ready;

        function new(string name = "physical_sink_schedule");
            super.new(name);
        endfunction

        task body();
            physical_sink_step step;
            step = new;
            start_item(step);
            step.ready = ready;
            finish_item(step);
        endtask
    endclass

    class physical_sink_trace extends uvm_subscriber #(physical_sink_sample);
        physical_sink_sample::sample_t rows[$];

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        virtual function void write(physical_sink_sample sample);
            rows.push_back(sample.pins);
        endfunction
    endclass

    class ingress_physical_sink_test extends uvm_test;
        `uvm_component_utils(ingress_physical_sink_test)
        physical_sink_agent active_sink, passive_sink;
        physical_sink_config active_config, passive_config;
        physical_sink_trace active_trace, passive_trace;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            int profile;
            super.build_phase(phase);
            profile = PRIMARY;
            void'($value$plusargs("profile=%d", profile));
            if (!(profile inside {PRIMARY, SMALL}))
                `uvm_fatal("SINK_PROFILE", "Unknown geometry")
            active_config = new;
            passive_config = new;
            if (!uvm_config_db #(virtual ingress_physical_sink_if)::get(this, "", "active", active_config.signals) ||
                !uvm_config_db #(virtual ingress_physical_sink_if)::get(this, "", "passive", passive_config.signals))
                `uvm_fatal("SINK_FIXTURE", "Both physical sink interfaces are required")
            active_config.ports = profile == SMALL ? 2 : 4;
            passive_config.ports = active_config.ports;
            active_config.mode = UVM_ACTIVE;
            passive_config.mode = UVM_PASSIVE;
            uvm_config_db #(physical_sink_config)::set(this, "active_sink", "cfg", active_config);
            uvm_config_db #(physical_sink_config)::set(this, "passive_sink", "cfg", passive_config);
            active_sink = physical_sink_agent::type_id::create("active_sink", this);
            passive_sink = physical_sink_agent::type_id::create("passive_sink", this);
            active_trace = new("active_trace", this);
            passive_trace = new("passive_trace", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            active_sink.monitor.samples.connect(active_trace.analysis_export);
            passive_sink.monitor.samples.connect(passive_trace.analysis_export);
        endfunction

        task run_phase(uvm_phase phase);
            int accepted[PORTS];
            bit stalled[PORTS];
            bit compared_reset;
            phase.raise_objection(this);
            if (passive_sink.driver != null || passive_sink.sequencer != null)
                `uvm_fatal("SINK_PASSIVE", "A passive sink must not have a driver or sequencer")
            passive_config.signals.external_control = 1;
            for (int edge_index = 0; edge_index < 20; edge_index++) begin
                physical_sink_schedule schedule;
                bit [PORTS-1:0] ready;
                ingress_e2e_pkg::egress_offer_t [PORTS-1:0] offered;
                ready = '0;
                offered = '0;
                for (int p = 0; p < active_config.ports; p++) begin
                    ready[p] = (edge_index + p + 1) % (p + 3) != 0;
                    if (edge_index != 8)
                        offered[p] = '{1, '{64'(257 * p + accepted[p]), 8'hff, 1'b0},
                            '{0, p, 0, 16'd64, 16'h1234, 2'd1, 1'b0}, p};
                end
                schedule = new;
                schedule.ready = ready;
                schedule.start(active_sink.sequencer);
                passive_config.signals.caller_ready = ready;
                active_config.signals.offered = offered;
                passive_config.signals.offered = offered;
                active_config.signals.reset_n = edge_index != 8;
                passive_config.signals.reset_n = edge_index != 8;
                #1ns;
                active_config.signals.clk = 1;
                passive_config.signals.clk = 1;
                #1ns;
                if (active_config.signals.ready != passive_config.signals.ready ||
                    active_config.signals.ready != (edge_index == 8 ? '0 : ready))
                    `uvm_fatal("SINK_READY", "Resolved ready diverged from the commanded interface")
                for (int p = 0; p < active_config.ports; p++) begin
                    if (offered[p].valid && active_config.signals.ready[p])
                        accepted[p]++;
                    if (offered[p].valid && !active_config.signals.ready[p])
                        stalled[p] = 1;
                end
                active_config.signals.clk = 0;
                passive_config.signals.clk = 0;
            end
            if (active_trace.rows.size() != passive_trace.rows.size() || active_trace.rows.size() != 21)
                `uvm_fatal("SINK_SAMPLES", "Missing or extra clock/reset observations")
            foreach (active_trace.rows[i]) begin
                if (active_trace.rows[i] != passive_trace.rows[i])
                    $fatal(1, "Physical sink observation %0d differs: active ready %b, passive ready %b",
                           i, active_trace.rows[i].ready, passive_trace.rows[i].ready);
                compared_reset |= !active_trace.rows[i].reset_n && active_trace.rows[i].ready == '0;
                `uvm_info("TM18_SINK_TRACE", $sformatf("%h", active_trace.rows[i]), UVM_LOW)
            end
            for (int p = 0; p < active_config.ports; p++)
                if (accepted[p] == 0 || !stalled[p])
                    `uvm_fatal("SINK_TRIGGER", "Each physical lane must accept and stall")
            if (!compared_reset)
                `uvm_fatal("SINK_TRIGGER", "No reset observation")
            `uvm_info("TM18_SINK_PASS", $sformatf("Matched %0d physical observations",
                                                  active_trace.rows.size()), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass
