class ingress_packet_observation extends uvm_sequence_item;
    `uvm_object_utils(ingress_packet_observation)
    ingress_e2e_pkg::packet_edge_t sampled;

    function new(string name = "ingress_packet_observation");
        super.new(name);
    endfunction
endclass

class ingress_packet_monitor extends uvm_monitor;
    `uvm_component_utils(ingress_packet_monitor)
    virtual ingress_packet_observe_if signals;
    uvm_analysis_port #(ingress_packet_observation) observations;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        observations = new("observations", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual ingress_packet_observe_if)::get(this, "", "packet_pins", signals))
            `uvm_fatal("PACKET_PINS", "Connect the passive packet observation interface")
    endfunction

    task run_phase(uvm_phase phase);
        bit was_reset;
        ingress_packet_observation item;
        forever begin
            @(posedge signals.clk or negedge signals.local_reset_n);
            item = new;
            item.sampled = signals.pins;
            item.sampled.reset_assertion = !signals.local_reset_n && !was_reset;
            item.sampled.active &= signals.local_reset_n;
            was_reset = !signals.local_reset_n;
            observations.write(item);
        end
    endtask
endclass

class ingress_packet_checker extends uvm_subscriber #(ingress_packet_observation);
    `uvm_component_utils(ingress_packet_checker)
    ingress_e2e_pkg::ingress_e2e_scoreboard reference;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        int profile;
        super.build_phase(phase);
        if (!uvm_config_db #(int)::get(this, "", "profile", profile) || !(profile inside {PRIMARY, SMALL}))
            `uvm_fatal("PACKET_PROFILE", "Set the packet scoreboard geometry")
        reference = new(profile);
    endfunction

    virtual function void write(ingress_packet_observation item);
        string alarm;
        alarm = reference.observe(item.sampled);
        if (alarm != "")
            `uvm_error(alarm, "Observed packet boundary violation")
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (reference.finish() != "")
            `uvm_error("E2E_NONEMPTY", "Packet scoreboard did not drain")
    endfunction
endclass
