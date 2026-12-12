class memory_tx_monitor extends uvm_component;
    `uvm_component_utils(memory_tx_monitor)
    virtual tm_memory_tx_smoke_if bus;
    uvm_analysis_port #(edge_t) checked_edges;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        checked_edges = new("checked_edges", this);
    endfunction

    function void build_phase(uvm_phase phase);
        if (!uvm_config_db#(virtual tm_memory_tx_smoke_if)::get(this, "", "bus", bus))
            `uvm_fatal("CONFIG", "Monitor interface unavailable")
    endfunction

    task run_phase(uvm_phase phase);
        edge_t sample;
        forever begin
            @(posedge bus.clk);
            if (!bus.sampling)
                continue;
            sample = bus.events;
            sample.drive = bus.drive;
            sample.old_state = bus.owners;
            #1ns;
            sample.settled = bus.owners;
            checked_edges.write(sample);
        end
    endtask
endclass
