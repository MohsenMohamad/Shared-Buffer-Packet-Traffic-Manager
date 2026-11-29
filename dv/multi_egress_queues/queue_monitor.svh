class queue_sample extends uvm_sequence_item;
    local observed_t value;

    function new(observed_t observed);
        super.new("queue_sample");
        value = observed;
    endfunction

    function observed_t read();
        return value;
    endfunction
endclass

class queue_monitor extends uvm_component;
    virtual queue_observation_if observation;
    uvm_analysis_port #(queue_sample) samples;

    function new(string name, uvm_component parent, virtual queue_observation_if bus);
        super.new(name, parent);
        observation = bus;
        samples = new("samples", this);
    endfunction

    task run_phase(uvm_phase phase);
        observed_t captured;
        queue_sample sealed_sample;
        int unsigned cycle = 0;
        forever begin
            @(posedge observation.clk);
            captured.reset_n = observation.reset_n;
            captured.cycle = cycle++;
            captured.epoch = observation.epoch;
            captured.selected = observation.selected;
            captured.published = observation.published;
            captured.before_edge = observation.views;
            #1;
            captured.events = observation.batch;
`ifdef QUEUE_PRODUCTION
            captured.binding_commit = observation.binding_commit;
`endif
            captured.after_edge = observation.views;
            sealed_sample = new(captured);
            samples.write(sealed_sample);
        end
    endtask
endclass
