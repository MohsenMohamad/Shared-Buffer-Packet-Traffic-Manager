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

    function void inject_visit(ref edge_t sample);
        foreach (sample.new_park[e]) begin
            int q = e*N_CLASS + int'(sample.old_state.cursor[e]);
            case (fault)
                "PARK_CAUSE", "VISIT_POSITION": begin
                    if (!sample.window[e] || sample.old_state.current_valid[e] ||
                        !sample.old_state.visit_open[q] || sample.binding[e].present ||
                        sample.old_state.heads[q].metadata.length <= sample.old_state.queue_balance[q][31:16])
                        continue;
                    if (fault == "PARK_CAUSE")
                        sample.new_park[e] = 1;
                    else
                        sample.settled.cursor[e] = sample.old_state.cursor[e] + class_id_t'(1);
                end
                "PARK_PEER_PRIORITY": begin
                    if (!sample.new_park[e] || !sample.binding[e].present || !sample.settled.current_valid[e])
                        continue;
                    sample.settled.current_valid[e] = 0;
                    sample.settled.cursor[e] = sample.old_state.cursor[e] + class_id_t'(1);
                end
                "PARK_SAVED_CREDIT": begin
                    if (!sample.new_park[e])
                        continue;
                    sample.settled.deficit[q] ^= deficit_t'(1);
                end
                default: return;
            endcase
            injected = 1;
            return;
        end
    endfunction

    function void inject(ref edge_t sample);
        if (fault == "" || injected)
            return;
        if (fault == "PARK_CAUSE" || fault == "VISIT_POSITION" ||
            fault == "PARK_PEER_PRIORITY" || fault == "PARK_SAVED_CREDIT") begin
            inject_visit(sample);
            return;
        end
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
