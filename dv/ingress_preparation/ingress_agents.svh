class ingress_bus_configuration extends uvm_object;
    `uvm_object_utils(ingress_bus_configuration)
    virtual ingress_stream_if signals;
    int ports, capacity;
    bit external_control;

    function new(string name = "ingress_bus_configuration");
        super.new(name);
    endfunction
endclass

virtual class ingress_domain_item extends uvm_sequence_item;
    function new(string name);
        super.new(name);
    endfunction

    pure virtual function void apply(ingress_bus_configuration cfg);
    pure virtual function void observe(ingress_bus_configuration cfg);
endclass

class ingress_source_item extends ingress_domain_item;
    `uvm_object_utils(ingress_source_item)
    ingress_t [PORTS-1:0] offered;
    bit [PORTS-1:0] ready;

    function new(string name = "ingress_source_item");
        super.new(name);
    endfunction

    virtual function void apply(ingress_bus_configuration cfg);
        cfg.signals.ingress = offered;
    endfunction

    virtual function void observe(ingress_bus_configuration cfg);
        offered = cfg.signals.ingress;
        ready = cfg.signals.ready;
    endfunction
endclass

class ingress_control_item extends ingress_domain_item;
    `uvm_object_utils(ingress_control_item)
    policy_t policy;
    bit run_enable;

    function new(string name = "ingress_control_item");
        super.new(name);
    endfunction

    function void validate(ingress_bus_configuration cfg);
        int protected_cells;
        for (int q = 0; q < cfg.ports * CLASS_COUNT; q++) begin
            protected_cells += int'(policy.minimum[q]);
            if (int'(policy.limit[q]) > cfg.capacity || int'(policy.minimum[q]) > cfg.capacity ||
                int'(policy.threshold[q]) > cfg.capacity || policy.threshold[q] == 0 ||
                int'(policy.alpha[q]) > MAX_ALPHA)
                `uvm_fatal("CONTROL_RANGE", $sformatf("Invalid policy for qid %0d", q))
        end
        if (protected_cells > cfg.capacity)
            `uvm_fatal("CONTROL_PROTECTED", "Protected budget exceeds capacity")
    endfunction

    virtual function void apply(ingress_bus_configuration cfg);
        validate(cfg);
        cfg.signals.policy = policy;
        cfg.signals.run_enable = run_enable;
    endfunction

    virtual function void observe(ingress_bus_configuration cfg);
        policy = cfg.signals.sampled_policy;
        run_enable = cfg.signals.sampled_run_enable;
    endfunction
endclass

class ingress_local_reset_item extends ingress_domain_item;
    `uvm_object_utils(ingress_local_reset_item)
    bit reset_assertion, rst_n;

    function new(string name = "ingress_local_reset_item");
        super.new(name);
    endfunction

    virtual function void apply(ingress_bus_configuration cfg);
        cfg.signals.reset_assertion = reset_assertion;
        cfg.signals.rst_n = rst_n;
    endfunction

    virtual function void observe(ingress_bus_configuration cfg);
        reset_assertion = cfg.signals.reset_assertion;
        rst_n = cfg.signals.rst_n;
    endfunction
endclass

class ingress_sink_item extends ingress_domain_item;
    `uvm_object_utils(ingress_sink_item)
    bit [PORTS-1:0] retire_ready;

    function new(string name = "ingress_sink_item");
        super.new(name);
    endfunction

    virtual function void apply(ingress_bus_configuration cfg);
        cfg.signals.retire_ready = retire_ready;
    endfunction

    virtual function void observe(ingress_bus_configuration cfg);
        retire_ready = cfg.signals.retire_ready;
    endfunction
endclass

class ingress_domain_driver #(type ITEM = ingress_source_item) extends uvm_driver #(ITEM);
    ingress_bus_configuration cfg;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        ITEM item;
        forever begin
            seq_item_port.get_next_item(item);
            item.apply(cfg);
            seq_item_port.item_done();
        end
    endtask
endclass

class ingress_domain_monitor #(type ITEM = ingress_source_item) extends uvm_monitor;
    ingress_bus_configuration cfg;
    uvm_analysis_port #(ITEM) observations;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        observations = new("observations", this);
    endfunction

    task run_phase(uvm_phase phase);
        ITEM item;
        forever begin
            @(cfg.signals.answered_id);
            item = new("observed");
            item.observe(cfg);
            observations.write(item);
        end
    endtask
endclass

class ingress_domain_agent #(type ITEM = ingress_source_item) extends uvm_agent;
    ingress_bus_configuration cfg;
    bit drive_enabled = 1;
    ingress_domain_driver #(ITEM) driver;
    ingress_domain_monitor #(ITEM) monitor;
    uvm_sequencer #(ITEM) sequencer;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        monitor = new("monitor", this);
        monitor.cfg = cfg;
        if (drive_enabled && get_is_active() == UVM_ACTIVE) begin
            driver = new("driver", this);
            driver.cfg = cfg;
            sequencer = new("sequencer", this);
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        if (driver != null)
            driver.seq_item_port.connect(sequencer.seq_item_export);
    endfunction
endclass

class ingress_clock_step extends uvm_sequence_item;
    `uvm_object_utils(ingress_clock_step)
    bit [PORTS-1:0] captured;
    bit drained;

    function new(string name = "ingress_clock_step");
        super.new(name);
    endfunction
endclass

class ingress_clock_driver extends uvm_driver #(ingress_clock_step);
    virtual ingress_stream_if signals;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        ingress_clock_step step;
        forever begin
            seq_item_port.get_next_item(step);
            signals.request_id++;
            wait (signals.answered_id == signals.request_id);
            step.captured = signals.ready;
            for (int p = 0; p < PORTS; p++)
                step.captured[p] &= signals.ingress[p].valid;
            step.drained = signals.drained;
            seq_item_port.item_done();
        end
    endtask
endclass

class ingress_virtual_sequencer extends uvm_sequencer #(ingress_clock_step);
    `uvm_component_utils(ingress_virtual_sequencer)
    ingress_bus_configuration cfg;
    uvm_sequencer #(ingress_clock_step) clock_steps;
    uvm_sequencer #(ingress_source_item) sources;
    uvm_sequencer #(ingress_control_item) controls;
    uvm_sequencer #(ingress_local_reset_item) resets;
    uvm_sequencer #(ingress_sink_item) sinks;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
endclass

class ingress_stream_agent extends uvm_agent;
    `uvm_component_utils(ingress_stream_agent)
    ingress_bus_configuration cfg;
    ingress_domain_agent #(ingress_source_item) sources;
    ingress_domain_agent #(ingress_control_item) controls;
    ingress_domain_agent #(ingress_local_reset_item) resets;
    ingress_domain_agent #(ingress_sink_item) sinks;
    ingress_clock_driver clock_driver;
    ingress_virtual_sequencer control;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual ingress_stream_if)::get(this, "", "streams", cfg.signals))
            `uvm_fatal("NO_STREAMS", "A live ingress interface is required")
        cfg.signals.external_control = cfg.external_control;

        sources = new("sources", this);
        controls = new("controls", this);
        resets = new("resets", this);
        sinks = new("sinks", this);
        sources.cfg = cfg;
        controls.cfg = cfg;
        resets.cfg = cfg;
        sinks.cfg = cfg;
        sources.drive_enabled = get_is_active() == UVM_ACTIVE;
        controls.drive_enabled = sources.drive_enabled && !cfg.external_control;
        resets.drive_enabled = sources.drive_enabled;
        sinks.drive_enabled = sources.drive_enabled;

        if (get_is_active() == UVM_ACTIVE) begin
            clock_driver = new("clock_driver", this);
            clock_driver.signals = cfg.signals;
            control = new("control", this);
            control.cfg = cfg;
            control.clock_steps = new("clock_steps", this);
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        if (control != null) begin
            control.sources = sources.sequencer;
            control.controls = controls.sequencer;
            control.resets = resets.sequencer;
            control.sinks = sinks.sequencer;
            clock_driver.seq_item_port.connect(control.clock_steps.seq_item_export);
        end
    endfunction
endclass
