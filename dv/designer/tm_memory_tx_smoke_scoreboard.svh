class memory_tx_scoreboard extends uvm_subscriber #(edge_t);
    `uvm_component_utils(memory_tx_scoreboard)
    memory_tx_model model;
    int trace_out, trace_in;
    string path;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        model = new;
    endfunction

    function void build_phase(uvm_phase phase);
        if ($value$plusargs("observed_out=%s", path)) begin
            trace_out = $fopen(path, "w");
            if (trace_out == 0)
                `uvm_fatal("REPLAY", "Cannot record observed edges")
        end
        if ($value$plusargs("observed_in=%s", path)) begin
            trace_in = $fopen(path, "r");
            if (trace_in == 0)
                `uvm_fatal("REPLAY", "Cannot open recorded edges")
        end
    endfunction

    function void check_phase(uvm_phase phase);
        edge_t extra;
        if (trace_out != 0)
            $fclose(trace_out);
        if (trace_in != 0) begin
            if ($fscanf(trace_in, "%h\n", extra) == 1)
                `uvm_fatal("REPLAY", "Unread observed edges at completion")
            $fclose(trace_in);
        end
    endfunction

    function edge_t normalized(edge_t sample);
        foreach (sample.egress[lane]) begin
            if (!sample.egress[lane].valid)
                sample.egress[lane] = '0;
            if (!sample.old_state.active[lane].present)
                sample.old_state.active[lane] = '0;
            if (!sample.old_state.next_owner[lane].present)
                sample.old_state.next_owner[lane] = '0;
            if (!sample.settled.active[lane].present)
                sample.settled.active[lane] = '0;
            if (!sample.settled.next_owner[lane].present)
                sample.settled.next_owner[lane] = '0;
            if (!sample.binding[lane].present)
                sample.binding[lane] = '0;
            if (!sample.tx_present[lane]) begin
                sample.tx_cell[lane] = '0;
                sample.tx_qid[lane] = '0;
                sample.tx_desc[lane] = '0;
            end
        end
        if (!sample.read_command.enable)
            sample.read_command = '0;
        if (!sample.capture.enable)
            sample.capture = '0;
        if (!sample.tx_lookup.enable) begin
            sample.tx_lookup = '0;
            sample.tx_next = '0;
        end
        if (!sample.abort_lookup.enable) begin
            sample.abort_lookup = '0;
            sample.abort_next = '0;
        end
        return sample;
    endfunction

    function void write(edge_t sample);
        edge_t recorded;
        model.step(sample);
        sample = normalized(sample);
        if (trace_out != 0)
            $fdisplay(trace_out, "%h", sample);
        if (trace_in != 0) begin
            if ($fscanf(trace_in, "%h\n", recorded) != 1 || sample !== recorded)
                `uvm_fatal("REPLAY", $sformatf("Observed edge differs at %0d", model.edge_id))
        end
    endfunction
endclass
