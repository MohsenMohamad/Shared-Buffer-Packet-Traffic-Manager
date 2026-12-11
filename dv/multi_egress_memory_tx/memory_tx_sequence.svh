typedef struct packed {
    bit reset_n;
    bit initialized, running, finish;
    bit [MAX_PORTS-1:0] ready;
    binding_t [MAX_PORTS-1:0] binding;
    write_t write_cell;
    return_t cleanup;
    lookup_t abort_lookup;
} drive_t;

class memory_tx_item extends uvm_sequence_item;
    drive_t pins;
    function new(string name = "memory_tx_item");
        super.new(name);
    endfunction
endclass

class memory_tx_driver extends uvm_driver #(memory_tx_item);
    virtual memory_tx_bus bus;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        memory_tx_item item;
        forever begin
            seq_item_port.get_next_item(item);
            @(negedge bus.clk);
            bus.reset_n = item.pins.reset_n;
            bus.initialized = item.pins.initialized;
            bus.running = item.pins.running;
            bus.ready = item.pins.ready;
            bus.bindings = item.pins.binding;
            bus.write_cell = item.pins.write_cell;
            bus.cleanup = item.pins.cleanup;
            bus.abort_request = item.pins.abort_lookup;
            bus.finish = item.pins.finish;
            @(posedge bus.clk);
            #4;
            seq_item_port.item_done();
        end
    endtask
endclass

class memory_tx_sequence extends uvm_sequence #(memory_tx_item);
    virtual memory_tx_bus bus;
    int ports, capacity, max_length, latency;
    int unsigned random_state;
    int active_edges;
    int unsigned seed;
    bit directed;
    drive_t pins;
    binding_t prepared[MAX_PORTS][2];

    function new(string name = "memory_tx_sequence");
        super.new(name);
    endfunction

    function automatic int unsigned draw();
        random_state ^= random_state << 13;
        random_state ^= random_state >> 17;
        random_state ^= random_state << 5;
        return random_state;
    endfunction

    task automatic step();
        memory_tx_item item;
        item = new();
        start_item(item);
        item.pins = pins;
        finish_item(item);
        if (pins.reset_n && pins.initialized && pins.running) active_edges++;
        pins.binding = '0;
        pins.write_cell = '0;
        pins.cleanup = '0;
        pins.abort_lookup = '0;
        pins.finish = 0;
    endtask

    task automatic restart();
        pins = '0;
        repeat (2) step();
        pins.reset_n = 1;
        step();
        pins.initialized = 1;
        step();
        pins.running = 1;
    endtask

    function automatic cell_id_t address_at(int desc, int position);
        int index;
        index = (ports == 4 ? 24 : 4) * desc + position;
        if (index % 2 == 0) return cell_id_t'(index / 2);
        return cell_id_t'(capacity - 1 - index / 2);
    endfunction

    function automatic cell_data_t payload(int key, int position);
        cell_data_t data;
        for (int byte_id = 0; byte_id < 64; byte_id++)
            data[8*byte_id +: 8] = 8'(key + 17*byte_id + 3*position);
        return data;
    endfunction

    task automatic load_frame(int port_id, int role, int length, int key,
                              int traffic_class = 0, bit [15:0] tag_value = 16'h5555);
        binding_t binding;
        int desc, count;
        desc = 2*port_id + role;
        count = (length + 63) / 64;
        binding = '{1, desc_id_t'(desc), address_at(desc, 0), 5'(count),
            '{2'((port_id + 1) % ports), 2'(port_id), 2'(traffic_class),
              16'(length), tag_value, 2'(key), 1'(key >> 2)}};
        prepared[port_id][role] = binding;
        for (int position = 0; position < count; position++) begin
            pins.write_cell = '{1, address_at(desc, position), payload(key, position),
                desc_id_t'(desc), 5'(position), position != 0, address_at(desc, position-1)};
            step();
        end
        // Separate old publication visibility from the final write.
        step();
    endtask

    task automatic drain_owners();
        pins.ready = '1;
        step();
        while (bus.stream.active_after != '0 || bus.stream.next_after != '0) step();
        repeat (2) step();
    endtask

    task automatic until_remaining(int port_id, int beats, bit ready = 1);
        pins.ready[port_id] = ready;
        while (int'(bus.stream.remaining_after[port_id]) != beats) step();
    endtask

    task automatic frame_witness(int length, bit stall_final);
        pins.ready = 0;
        load_frame(0, 0, length, 0);
        pins.binding[0] = prepared[0][0];
        step();
        repeat (latency + 3) step();
        until_remaining(0, 1);
        if (stall_final) begin
            pins.ready[0] = 0;
            repeat (3) step();
        end
        drain_owners();
    endtask

    task automatic return_cross();
        int mask;
        for (int traffic_class = 0; traffic_class < 4; traffic_class++) begin
            for (int count = 1; count <= ports; count++) begin
                for (int first = 0; first < ports; first++) begin
                    mask = 0;
                    pins.ready = 0;
                    for (int i = 0; i < count; i++) mask[(first + 2*i) % ports] = 1;
                    if (ports == 4 && count == 2 && first == 3) mask = 4'b1001;
                    else if ($countones(mask) != count) begin
                        mask = 0;
                        for (int i = 0; i < count; i++) mask[(first + i) % ports] = 1;
                    end
                    for (int port_id = 0; port_id < ports; port_id++) begin
                        if (!mask[port_id]) continue;
                        load_frame(port_id, 0, 64, 0, traffic_class);
                    end
                    for (int port_id = 0; port_id < ports; port_id++)
                        if (mask[port_id]) pins.binding[port_id] = prepared[port_id][0];
                    step();
                    repeat (ports + latency + 2) step();
                    pins.ready = 4'(mask);
                    drain_owners();
                end
            end
        end
    endtask

    task automatic full_and_handoff();
        int length;
        length = ports == 4 ? 449 : 129;
        pins.ready = '0;
        load_frame(0, 0, length, 7);
        load_frame(0, 1, 192, 7);
        pins.binding[0] = prepared[0][0];
        step();
        if (ports == 4) begin
            repeat (10) step();
            until_remaining(0, (length + 7) / 8 - 8);
            until_remaining(0, 17);
            step();
        end else begin
            repeat (8) step();
            step(); // At 17 remaining the next binding is absent.
            until_remaining(0, 16);
        end
        pins.ready = '0;
        pins.binding[0] = prepared[0][1];
        step();
        repeat (10) step();
        until_remaining(0, 1);
        pins.ready = '0;
        repeat (2) step();
        pins.ready[0] = 1;
        step();
        pins.ready = '0;
        repeat (2) step();
        drain_owners();

        pins.ready = '0;
        load_frame(0, 0, 60, 2);
        load_frame(0, 1, 64, 3);
        pins.binding[0] = prepared[0][0];
        step();
        until_remaining(0, 1);
        pins.ready = '0;
        repeat (2) step();
        pins.ready[0] = 1;
        pins.binding[0] = prepared[0][1];
        step();
        drain_owners();
    endtask

    task automatic reset_witnesses();
        int length, reuse_role;
        for (int old_id = 0; old_id < 2; old_id++) begin
            for (int phase = 0; phase < 8; phase++) begin
                pins.ready = '0;
                length = phase == 3 ? (ports == 4 ? 449 : 129) : 65;
                reuse_role = phase == 7 ? 1 : 0;
                load_frame(0, 0, length, 0);
                if (phase == 7 || (phase == 3 && ports == 2))
                    load_frame(0, 1, 192, 1);
                pins.binding[0] = prepared[0][0];
                step();
                case (phase)
                    1: step();
                    2: repeat (latency+1) step();
                    3: begin
                        if (ports == 2) begin
                            until_remaining(0, 16);
                            pins.ready = '0;
                            pins.binding[0] = prepared[0][1];
                            step();
                        end
                        repeat (10) step();
                    end
                    4: until_remaining(0, 5);
                    5, 6: begin
                        until_remaining(0, phase == 5 ? 2 : 1);
                        pins.ready = '0;
                        repeat (2) step();
                    end
                    7: begin
                        until_remaining(0, 1);
                        pins.binding[0] = prepared[0][1];
                        step();
                    end
                    default: ;
                endcase
                restart();
                if (old_id == 1) begin
                    load_frame(0, reuse_role, 65, 80 + phase);
                    pins.binding[0] = prepared[0][reuse_role];
                end else begin
                    load_frame(1, 0, 65, 80 + phase, 0, 16'h0f01);
                    pins.binding[1] = prepared[1][0];
                end
                step();
                drain_owners();
            end
        end
    endtask

    `include "memory_tx_directed.svh"

    task automatic run_directed();
        for (int length = 60; length <= 73; length++) begin
            frame_witness(length, 0);
            frame_witness(length, 1);
        end
        for (int length = 127; length <= 129; length++) frame_witness(length, 1);
        frame_witness(max_length-1, 1);
        frame_witness(max_length, 1);
        latency_pattern();
        return_cross();
        full_and_handoff();
        exchange_witness(0);
        exchange_witness(1);
        promotion_with_capture(0);
        promotion_with_capture(1);
        link_overlap_and_reuse();
        reset_witnesses();
        idle_rotation();
    endtask

    task automatic random_round();
        int length, second_length, key, traffic_class;
        int remaining;
        bit [MAX_PORTS-1:0] waiting_next;
        pins.ready = '0;
        for (int port_id = 0; port_id < ports; port_id++) begin
            length = 60 + int'(draw() % (max_length - 59));
            second_length = 60 + int'(draw() % (max_length - 59));
            key = int'(draw());
            traffic_class = int'(draw() % 4);
            load_frame(port_id, 0, length, key, traffic_class);
            load_frame(port_id, 1, second_length, key, (traffic_class + 1) % 4);
        end
        for (int port_id = 0; port_id < ports; port_id++)
            pins.binding[port_id] = prepared[port_id][0];
        step();
        waiting_next = 4'((1 << ports) - 1);
        do begin
            for (int port_id = 0; port_id < ports; port_id++) begin
                pins.ready[port_id] = draw() % 4 != 0;
                remaining = int'(bus.stream.remaining_after[port_id]);
                if (waiting_next[port_id] && remaining <= 16 && (draw() % 8 < 3 || remaining == 0)) begin
                    pins.binding[port_id] = prepared[port_id][1];
                    waiting_next[port_id] = 0;
                end
            end
            step();
        end while (waiting_next != 0 || bus.stream.active_after != '0);
    endtask

    virtual task body();
        random_state = seed;
        active_edges = 0;
        restart();
        if (directed) run_directed();
        else while (active_edges < 4096) random_round();
        drain_owners();
        pins.finish = 1;
        step();
    endtask
endclass
