typedef struct packed {
    bit reset_n, initialized, running, finish;
} control_pins_t;

typedef struct packed {
    binding_t [MAX_PORTS-1:0] binding, arrivals;
    binding_t publication;
    write_t write_cell;
    return_t cleanup;
    lookup_t abort_lookup;
    logic [6:0] valid_bytes;
    write_fault_t fault;
    pool_request_t pool_requests;
    logic [MAX_PORTS-1:0] service_staged;
    logic [1:0] idle_policy;
} producer_pins_t;

class memory_tx_config extends uvm_object;
    virtual memory_tx_bus bus;
    int profile, latency;
    int stage;
    bit production;
    workload_t workload;
    uvm_active_passive_enum producer_role = UVM_ACTIVE;
    uvm_active_passive_enum sink_role = UVM_ACTIVE;
    uvm_active_passive_enum reset_role = UVM_ACTIVE;
    uvm_active_passive_enum ram_role = UVM_ACTIVE;

    function new(string name = "memory_tx_config");
        super.new(name);
    endfunction
endclass

class memory_tx_pin_item #(type PINS = control_pins_t) extends uvm_sequence_item;
    PINS pins;
    function new(string name = "memory_tx_pin_item");
        super.new(name);
    endfunction
endclass

typedef memory_tx_pin_item #(control_pins_t) reset_item_t;
typedef memory_tx_pin_item #(producer_pins_t) producer_item_t;
typedef memory_tx_pin_item #(logic [MAX_PORTS-1:0]) sink_item_t;
typedef memory_tx_pin_item #(ram_pins_t) ram_item_t;

class memory_tx_pin_driver #(type ITEM = reset_item_t) extends uvm_driver #(ITEM);
    virtual memory_tx_bus bus;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    virtual function void apply(ITEM item);
        `uvm_fatal("CONFIG", "Pin driver has no adapter")
    endfunction

    virtual task run_phase(uvm_phase phase);
        ITEM item;
        forever begin
            seq_item_port.get_next_item(item);
            @(negedge bus.clk);
            apply(item);
            @(posedge bus.clk);
            #4;
            seq_item_port.item_done();
        end
    endtask
endclass

class memory_tx_reset_driver extends memory_tx_pin_driver #(reset_item_t);
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    virtual function void apply(reset_item_t item);
        bus.reset_n = item.pins.reset_n;
        bus.initialized = item.pins.initialized;
        bus.running = item.pins.running;
        bus.finish = item.pins.finish;
    endfunction
endclass

class memory_tx_sink_driver extends memory_tx_pin_driver #(sink_item_t);
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    virtual function void apply(sink_item_t item);
        bus.ready = item.pins;
    endfunction
endclass

class memory_tx_producer_driver extends memory_tx_pin_driver #(producer_item_t);
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    virtual function void apply(producer_item_t item);
        bus.bindings = item.pins.binding;
        bus.write_cell = item.pins.write_cell;
        bus.cleanup = item.pins.cleanup;
        bus.abort_request = item.pins.abort_lookup;
        bus.arrivals = item.pins.arrivals;
        bus.service_staged = item.pins.service_staged;
        bus.publication = item.pins.publication;
        bus.write_valid_bytes = item.pins.valid_bytes;
        bus.write_fault = item.pins.fault;
        bus.pool_requests = item.pins.pool_requests;
        bus.idle_policy = item.pins.idle_policy;
    endfunction
endclass

class memory_tx_ram_driver extends memory_tx_pin_driver #(ram_item_t);
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    virtual function void apply(ram_item_t item);
        bus.ram_policy = item.pins;
    endfunction
endclass

class memory_tx_pin_sequence #(type ITEM = reset_item_t) extends uvm_sequence #(ITEM);
    function new(string name = "memory_tx_pin_sequence");
        super.new(name);
    endfunction

    task send(ITEM item);
        start_item(item);
        finish_item(item);
    endtask
endclass

class memory_tx_virtual_sequencer extends uvm_sequencer #(uvm_sequence_item);
    uvm_sequencer #(producer_item_t) producer;
    uvm_sequencer #(sink_item_t) sink;
    uvm_sequencer #(reset_item_t) reset_agent;
    uvm_sequencer #(ram_item_t) ram;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
endclass
