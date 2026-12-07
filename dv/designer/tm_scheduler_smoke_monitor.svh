class scheduler_monitor extends uvm_component;
    `uvm_component_utils(scheduler_monitor)
    virtual tm_scheduler_smoke_if bus;
    uvm_analysis_port #(edge_t) observed;
    string fault;
    bit injected;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        observed = new("observed", this);
    endfunction

    function void build_phase(uvm_phase phase);
        if (!uvm_config_db#(virtual tm_scheduler_smoke_if)::get(this, "", "bus", bus))
            `uvm_fatal("CONFIG", "Missing scheduler monitor interface")
        void'($value$plusargs("fault=%s", fault));
    endfunction

    function void inject(ref edge_t sample);
        if (fault == "" || injected)
            return;
        foreach (sample.binding[e]) begin
            if (!sample.binding[e].present)
                continue;
            for (int slot = 0; slot < FRAME_SLOTS; slot++) begin
                if (!sample.controls[e][slot].write)
                    continue;
                case (fault)
                    "SLOT_MISSING": sample.controls[e][slot].write = 0;
                    "SLOT_DUPLICATE": begin
                        sample.controls[e][1-slot].write = 1;
                        sample.capture[e][1-slot] = sample.capture[e][slot];
                    end
                    "SLOT_DESTINATION": begin
                        sample.controls[e][slot].write = 0;
                        sample.controls[e][1-slot].write = 1;
                        sample.capture[e][1-slot] = sample.capture[e][slot];
                        sample.capture[e][slot] = '0;
                    end
                    default: `uvm_fatal("CONFIG", {"Unknown fault ", fault})
                endcase
                injected = 1;
                return;
            end
        end
    endfunction

    task run_phase(uvm_phase phase);
        edge_t sample;
        forever begin
            @(posedge bus.clk);
            if (!bus.sampling)
                continue;
            sample = bus.events;
            sample.pins = bus.pins;
            sample.old_state = normalized(bus.state);
            if (!sample.published.present)
                sample.published = '0;
            foreach (sample.binding[e]) begin
                if (!sample.binding[e].present)
                    sample.binding[e] = '0;
                if (!sample.dispatched[e].present)
                    sample.dispatched[e] = '0;
                if (!sample.selection[e].present)
                    sample.selection[e] = '0;
            end
            #1ns;
            sample.settled = normalized(bus.state);
            inject(sample);
            observed.write(sample);
        end
    endtask
endclass
