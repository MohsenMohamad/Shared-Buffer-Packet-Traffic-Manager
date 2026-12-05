`ifdef QUEUE_COMPACT_PREPARATION
typedef compact_observed_t queue_sample_data_t;
`else
typedef observed_t queue_sample_data_t;
`endif

class queue_sample extends uvm_sequence_item;
    local queue_sample_data_t value;

    function new(queue_sample_data_t observed);
        super.new("queue_sample");
        value = observed;
    endfunction

    function queue_sample_data_t read();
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
        queue_sample_data_t captured;
        queue_sample sealed_sample;
        int unsigned cycle = 0;
        forever begin
            @(posedge observation.clk);
            captured.reset_n = observation.reset_n;
            captured.cycle = cycle++;
            captured.epoch = observation.epoch;
            captured.selected = observation.selected;
`ifdef QUEUE_COMPACT_PREPARATION
            captured.offered = observation.compact_offered;
            captured.before_edge = observation.compact_views;
            #1;
            captured.modeled = observation.modeled;
            captured.commits = observation.compact_commits;
`else
            captured.published = observation.published;
            captured.before_edge = observation.views;
            #1;
            captured.events = observation.batch;
`ifdef QUEUE_PRODUCTION
            captured.binding_commit = observation.binding_commit;
`endif
            captured.after_edge = observation.views;
`endif
            sealed_sample = new(captured);
            samples.write(sealed_sample);
        end
    endtask
endclass
