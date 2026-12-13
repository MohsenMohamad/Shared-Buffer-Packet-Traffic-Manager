interface memory_tx_bus(input logic clk);
    import memory_tx_model_pkg::*;
    import memory_tx_observation_pkg::*;
    caller_t caller;
    memory_t memory;
    stream_t stream;
    tx_edge_t sampled;
    physical_slots_t physical_slots;
    physical_memory_t physical_memory;
    cell_id_t settled_link;
    physical_frames_t physical_frames;
    pool_request_t pool_requests;
    pool_pins_t pool_pins, sampled_pool;
    write_t allocated_cell;
    logic reset_n = 0;
    logic [MAX_PORTS-1:0] expected_eligible;
    logic serializer_done;
    logic initialized, running, finish;
    logic [MAX_PORTS-1:0] ready;
    binding_t [MAX_PORTS-1:0] bindings;
    write_t write_cell;
    binding_t [MAX_PORTS-1:0] arrivals;
    logic [MAX_PORTS-1:0] service_staged;
    logic [1:0] idle_policy;
    binding_t publication;
    logic [6:0] write_valid_bytes;
    write_fault_t write_fault;
    ram_write_t ram_write;
    cell_data_t ram_read_data;
    ram_pins_t ram_policy;
    return_t cleanup;
    lookup_t abort_request;
endinterface

// Preparation fixture with separate RAM, scheduler and serializer state.
// It produces signals for the passive monitors, including real idle edges.
module memory_tx_fixture #(parameter int PORTS = 4, LATENCY = 1)(memory_tx_bus bus);
    import memory_tx_model_pkg::*;

    typedef struct packed {
        logic reserved, filled;
        cell_id_t address;
        desc_id_t desc;
        logic [4:0] position;
        cell_data_t word;
    } buffer_t;

    cell_id_t links[1024];
    issue_t routing[2];
    binding_t active[MAX_PORTS], successor[MAX_PORTS];
    int beats_left[MAX_PORTS], cell_read_index[256];
    cell_id_t read_cell[256];
    buffer_t buffers[MAX_PORTS][6];
    int priority_port;
    int next_priority;

    function automatic int beats(binding_t owner);
        return (int'(owner.metadata.length) + 7) / 8;
    endfunction

    function automatic int open_slot(int port_id);
        for (int slot = 5; slot >= 0; slot--)
            if (!buffers[port_id][slot].reserved) return slot;
        return -1;
    endfunction

    function automatic binding_t readable_owner(int port_id);
        binding_t owner;
        owner = active[port_id];
        if (!owner.present || cell_read_index[owner.desc] == int'(owner.cells))
            owner = successor[port_id];
        if (!owner.present || cell_read_index[owner.desc] == int'(owner.cells)) return '0;
        return owner;
    endfunction

    task automatic drive_stream(int port_id);
        binding_t owner;
        buffer_t payload;
        offer_t output_beat;
        int position, offset;
        owner = active[port_id];
        if (!owner.present) return;

        position = beats(owner) - beats_left[port_id];
        offset = position % 8;
        for (int slot = 0; slot < 6; slot++) begin
            payload = buffers[port_id][slot];
            if (!payload.filled || payload.desc != owner.desc ||
                int'(payload.position) != position / 8) continue;

            output_beat.valid = 1;
            output_beat.metadata = owner.metadata;
            output_beat.last = beats_left[port_id] == 1;
            output_beat.keep = '1;
            if (output_beat.last && owner.metadata.length[2:0] != 0)
                output_beat.keep = 8'((1 << owner.metadata.length[2:0]) - 1);
            output_beat.data = payload.word[offset*64 +: 64];
            bus.stream.offer[port_id] = output_beat;
            if (!bus.ready[port_id]) return;

            bus.stream.accept[port_id] = '{1, output_beat.last};
            if (output_beat.last || offset == 7) begin
                bus.stream.returns[port_id] = '{1, output_beat.last, payload.address,
                    owner.desc, {2'(port_id), owner.metadata.traffic_class}};
                bus.stream.return_count[port_id] = 1;
            end
            return;
        end
    endtask

    task automatic drive_issue();
        binding_t owner;
        cell_id_t address;
        int port_id, slot;
        for (int offset = 0; offset < PORTS; offset++) begin
            port_id = (priority_port + offset) % PORTS;
            owner = readable_owner(port_id);
            slot = open_slot(port_id);
            if (!owner.present || slot < 0) continue;
            address = read_cell[owner.desc];
            bus.memory.issue = '{1, 2'(port_id), 3'(slot), owner.desc, address,
                5'(cell_read_index[owner.desc]),
                cell_read_index[owner.desc] != int'(owner.cells) - 1, links[address]};
            if (!bus.memory.issue.lookup) bus.memory.issue.next_cell = 10'h3ff;
            bus.memory.issue_count = 1;
            next_priority = (port_id + 1) % PORTS;
            return;
        end
    endtask

    // RAM output is a word on every edge. Only the calendar predicts its meaning.
    always @(negedge bus.clk) begin
        #1;
        bus.caller = '0;
        bus.memory = '0;
        bus.stream = '0;
        bus.caller.reset_n = bus.reset_n;
        bus.caller.initialized = bus.initialized;
        bus.caller.running = bus.running;
        bus.caller.finish = bus.finish;
        bus.caller.ready = bus.ready;
        bus.memory.raw_read_data = bus.ram_read_data;
        bus.memory.cursor_before = 2'(priority_port);
        next_priority = priority_port;
        if (bus.reset_n && bus.initialized && bus.running) begin
            bus.caller.binding = bus.bindings;
            bus.memory.write_cell = bus.write_cell;
            bus.memory.cleanup = bus.cleanup;
            bus.memory.abort_lookup = bus.abort_request;
            if (bus.abort_request.present)
                bus.memory.abort_lookup.result = links[bus.abort_request.address];
            for (int port_id = 0; port_id < PORTS; port_id++) begin
                bus.caller.active_owner[port_id] = active[port_id];
                bus.caller.next_owner[port_id] = successor[port_id];
                bus.caller.remaining[port_id] = 8'(beats_left[port_id]);
                drive_stream(port_id);
            end
            drive_issue();
            if (routing[LATENCY-1].present) begin
                bus.memory.capture = '{1, routing[LATENCY-1].egress_id,
                    routing[LATENCY-1].slot, bus.memory.raw_read_data};
                bus.memory.capture_count = 1;
            end
            bus.stream.returns[PORTS] = bus.cleanup;
            bus.stream.return_count[PORTS] = 2'(bus.cleanup.cell_return ||
                                                 bus.cleanup.desc_return);
        end
    end

    task automatic clear_control();
        priority_port = 0;
        foreach (routing[index]) routing[index] = '0;
        foreach (active[port_id]) begin
            active[port_id] = '0;
            successor[port_id] = '0;
            beats_left[port_id] = 0;
        end
        foreach (buffers[port_id, slot]) buffers[port_id][slot] = '0;
    endtask

    task automatic accept_bindings();
        binding_t owner;
        for (int port_id = 0; port_id < PORTS; port_id++) begin
            if (bus.stream.accept[port_id].beat) beats_left[port_id]--;
            if (bus.stream.accept[port_id].frame_final) begin
                active[port_id] = successor[port_id];
                successor[port_id] = '0;
                beats_left[port_id] = beats(active[port_id]);
            end
            owner = bus.caller.binding[port_id];
            if (!owner.present) continue;
            cell_read_index[owner.desc] = 0;
            read_cell[owner.desc] = owner.first_cell;
            if (active[port_id].present) successor[port_id] = owner;
            else begin
                active[port_id] = owner;
                beats_left[port_id] = beats(owner);
            end
        end
    endtask

    task automatic update_reservations();
        issue_t issued;
        capture_t captured;
        return_t returned;
        issued = bus.memory.issue;
        captured = bus.memory.capture;
        routing[1] = routing[0];
        routing[0] = issued;
        if (issued.present) begin
            cell_read_index[issued.desc]++;
            if (issued.lookup) read_cell[issued.desc] = issued.next_cell;
            buffers[issued.egress_id][issued.slot] =
                '{1, 0, issued.address, issued.desc, issued.position, '0};
        end
        if (captured.present) begin
            buffers[captured.egress_id][captured.slot].filled = 1;
            buffers[captured.egress_id][captured.slot].word = captured.data;
        end
        for (int port_id = 0; port_id < PORTS; port_id++) begin
            returned = bus.stream.returns[port_id];
            if (!returned.cell_return) continue;
            for (int slot = 0; slot < 6; slot++) begin
                if (buffers[port_id][slot].reserved &&
                    buffers[port_id][slot].address == returned.address)
                    buffers[port_id][slot] = '0;
            end
        end
    endtask

    always @(negedge bus.reset_n) clear_control();

    always @(posedge bus.clk) begin
        if (!bus.reset_n) clear_control();
        else if (bus.initialized && bus.running) begin
            update_reservations();
            accept_bindings();
            priority_port = next_priority;
            if (bus.memory.write_cell.present) begin
                if (bus.memory.write_cell.append)
                    links[bus.memory.write_cell.predecessor] = bus.memory.write_cell.address;
            end
        end
        #1;
        bus.memory.cursor_after = 2'(priority_port);
        for (int port_id = 0; port_id < PORTS; port_id++) begin
            bus.stream.active_after[port_id] = active[port_id];
            bus.stream.next_after[port_id] = successor[port_id];
            bus.stream.remaining_after[port_id] = 8'(beats_left[port_id]);
        end
    end
endmodule

// The pin adapter and storage agent see only the committed write command.
module memory_tx_write_adapter #(parameter int PORTS = 4)(memory_tx_bus bus);
    import memory_tx_observation_pkg::*;
    assign bus.ram_write.enable = bus.reset_n && bus.initialized && bus.running &&
                                  bus.write_cell.present;
    assign bus.ram_write.address = bus.write_cell.address ^
        (bus.write_fault == WRITE_ADDRESS_FAULT ? 10'd1 : 10'd0);
    assign bus.ram_write.data = bus.write_cell.data ^
        (bus.write_fault == WRITE_BYTE_FAULT ? 512'd1 : 512'd0);
endmodule

module memory_tx_ram_agent #(parameter int LATENCY = 1)(memory_tx_bus bus);
    import memory_tx_model_pkg::*;
    cell_data_t storage[1024];
    cell_data_t response[2], old_word;
    bit due[2];
    logic read_enable;
    cell_id_t read_address;
    assign read_enable = bus.physical_memory.connected ?
        bus.physical_memory.read_enable : bus.memory.issue.present;
    assign read_address = bus.physical_memory.connected ?
        bus.physical_memory.read_address : bus.memory.issue.address;
    assign bus.ram_read_data = due[LATENCY-1] ? response[LATENCY-1] :
        (bus.ram_policy.override_idle ? bus.ram_policy.idle_data : old_word);

    // Keep both the array and the physical RAM response pipe through local reset.
    always @(posedge bus.clk) begin
        response[1] <= response[0];
        due[1] <= due[0];
        due[0] <= read_enable;
        if (read_enable) response[0] <= storage[read_address];
        if (bus.ram_write.enable) storage[bus.ram_write.address] <= bus.ram_write.data;
        if (due[LATENCY-1]) old_word <= response[LATENCY-1];
        else old_word <= {old_word[503:0], old_word[511:504]} ^ 512'hcc;
    end
endmodule
