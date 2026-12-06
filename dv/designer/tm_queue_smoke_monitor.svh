class queue_monitor extends uvm_component;
    `uvm_component_utils(queue_monitor)
    virtual tm_queue_smoke_if bus;
    uvm_analysis_port #(edge_t) observed;
    int edge_number = 0;
    string fault;
    bit injected;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        observed = new("observed", this);
    endfunction

    function void build_phase(uvm_phase phase);
        if (!uvm_config_db#(virtual tm_queue_smoke_if)::get(this, "", "bus", bus))
            `uvm_fatal("CONFIG", "Missing passive monitor interface")
        void'($value$plusargs("fault=%s", fault));
    endfunction

    function void inject_fault(ref edge_t sample);
        // Each corruption changes one observation in the shared directed witness.
        if (injected || fault == "")
            return;
        case (fault)
            "BYPASS": if (edge_number == 3) begin
                sample.binding[0] = sample.pins.publication;
                sample.dispatched[0] = '{1'b1, sample.binding[0].qid, sample.binding[0].desc};
            end else return;
            "LOST_EXCHANGE": if (edge_number == 4) sample.depth[0] = '0; else return;
            "WRONG_SUCCESSOR": if (edge_number == 7)
                sample.heads[0] = '{1'b1, sample.binding[0].desc, sample.binding[0].metadata};
            else return;
            "DROPPED_HIGH_LANE": if (edge_number == 7) begin
                sample.binding[N_TX-1] = '0;
                sample.dispatched[N_TX-1] = '0;
            end else return;
            "OWNERSHIP": if (edge_number == 7)
                sample.binding[0].metadata.source ^= rx_id_t'(1);
            else return;
            "DISPATCH_RECORD": if (edge_number == 7)
                sample.dispatched[0].desc ^= desc_id_t'(1);
            else return;
            "STALE_METADATA": if (edge_number == 10)
                sample.heads[0].metadata.original_ecn ^= 2'b01;
            else return;
            "ACTIVE_DRIFT": if (edge_number == 3) sample.active[N_Q-1] = 1; else return;
            "STALL_COMMIT": if (edge_number == 6) begin
                sample.binding[0] = '{1'b1, qid_t'(0), sample.heads[0].desc, sample.heads[0].metadata};
                sample.dispatched[0] = '{1'b1, sample.binding[0].qid, sample.binding[0].desc};
            end else return;
            default: `uvm_fatal("CONFIG", {"Unknown detector ", fault})
        endcase
        injected = 1;
    endfunction

    task run_phase(uvm_phase phase);
        edge_t sample;
        forever begin
            @(posedge bus.clk);
            if (!bus.sampling)
                continue;
            edge_number++;
            sample = '0;
            sample.pins = bus.pins;
            if (bus.published.present) sample.published = bus.published;
            foreach (sample.binding[e]) begin
                if (bus.binding[e].present) sample.binding[e] = bus.binding[e];
                if (bus.dispatched[e].present) sample.dispatched[e] = bus.dispatched[e];
            end
            #1ns;
            sample.depth = bus.depth;
            sample.active = bus.active;
            foreach (sample.heads[q])
                if (bus.heads[q].present) sample.heads[q] = bus.heads[q];
            inject_fault(sample);
            observed.write(sample);
        end
    endtask
endclass
