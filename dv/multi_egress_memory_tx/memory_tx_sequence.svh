typedef struct packed {
    bit reset_n;
    bit initialized, running, finish;
    bit [MAX_PORTS-1:0] ready;
    binding_t [MAX_PORTS-1:0] binding;
    write_t write_cell;
    return_t cleanup;
    lookup_t abort_lookup;
} drive_t;

class memory_tx_sequence extends uvm_sequence #(uvm_sequence_item);
    memory_tx_virtual_sequencer agents;
    memory_tx_pin_sequence #(producer_item_t) producer;
    memory_tx_pin_sequence #(sink_item_t) sink;
    memory_tx_pin_sequence #(reset_item_t) reset_actor;
    memory_tx_pin_sequence #(ram_item_t) ram_actor;
    producer_pins_t extra_pins;
    ram_pins_t ram_policy;
    virtual memory_tx_bus bus;
    int ports, capacity, max_length, latency;
    int stage;
    int active_edges;
    int minimum_edges = 4096;
    int unsigned seed;
    bit directed;
    bit length_sweep;
    string plant_witness;
    bit plant_neighbor;
    drive_t pins;
    binding_t prepared[MAX_PORTS][2];

    function new(string name = "memory_tx_sequence");
        super.new(name);
    endfunction

    virtual task step();
        producer_item_t upstream_item;
        sink_item_t ready_item;
        reset_item_t control_item;
        ram_item_t memory_item;
        upstream_item = new();
        ready_item = new();
        control_item = new();
        memory_item = new();
        memory_item.pins = ram_policy;
        upstream_item.pins = extra_pins;
        upstream_item.pins.binding = pins.binding;
        upstream_item.pins.write_cell = pins.write_cell;
        upstream_item.pins.cleanup = pins.cleanup;
        upstream_item.pins.abort_lookup = pins.abort_lookup;
        ready_item.pins = pins.ready;
        control_item.pins = '{pins.reset_n, pins.initialized, pins.running, pins.finish};
        fork
            producer.send(upstream_item);
            sink.send(ready_item);
            reset_actor.send(control_item);
            if (agents.ram != null) ram_actor.send(memory_item);
        join
        extra_pins = '0;
        if (bus.sampled.caller.reset_n && bus.sampled.caller.initialized &&
            bus.sampled.caller.running) active_edges++;
        pins.binding = '0;
        pins.write_cell = '0;
        pins.cleanup = '0;
        pins.abort_lookup = '0;
        pins.finish = 0;
    endtask

    task automatic restart(bit cover_native_policy = 0);
        pins = '0;
        repeat (2) step();
        pins.reset_n = 1;
        step();
        pins.initialized = 1;
        step();
        if (cover_native_policy) begin
            extra_pins.idle_policy = 1;
            step();
            extra_pins.idle_policy = 2;
            step();
            step();
        end
        pins.running = 1;
        if (stage >= 2) step();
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

    task automatic commit_bindings();
        binding_t [MAX_PORTS-1:0] requested;
        logic [MAX_PORTS-1:0] sink_ready;
        if (stage >= 2) begin
            requested = pins.binding;
            sink_ready = pins.ready;
            pins.ready = '0;
            for (int lane = 0; lane < ports; lane++) begin
                if (!requested[lane].present) continue;
                extra_pins.publication = requested[lane];
                step();
            end
            pins.ready = sink_ready;
        end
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

    task automatic frame_witness(int length, bit stall_final, int key = 0);
        pins.ready = 0;
        load_frame(0, 0, length, key);
        pins.binding[0] = prepared[0][0];
        commit_bindings();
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
                    if (ports == 4 && count == 2 && first == 3) mask = 9;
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
                    commit_bindings();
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
        commit_bindings();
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
        commit_bindings();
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
        commit_bindings();
        until_remaining(0, 1);
        pins.ready = '0;
        repeat (2) step();
        pins.ready[0] = 1;
        pins.binding[0] = prepared[0][1];
        commit_bindings();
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
                commit_bindings();
                case (phase)
                    1: step();
                    2: repeat (latency+1) step();
                    3: begin
                        if (ports == 2) begin
                            until_remaining(0, 16);
                            pins.ready = '0;
                            pins.binding[0] = prepared[0][1];
                            commit_bindings();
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
                        commit_bindings();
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
                commit_bindings();
                drain_owners();
            end
        end
    endtask

    `include "memory_tx_directed.svh"

    task automatic plant_frame(int lane, int length, int key, bit always_ready,
                               bit hold_final, bit cancel_read, bit tag_trigger);
        pins.ready = '0;
        load_frame(lane, 0, length, key, 0, tag_trigger ? 16'h5a31 : 16'h5a30);
        pins.binding[lane] = prepared[lane][0];
        commit_bindings();
        if (cancel_read) begin
            step();
            restart();
        end else begin
            if (!always_ready) repeat (latency+4) step();
            if (hold_final) begin
                until_remaining(lane, 1);
                pins.ready[lane] = 0;
                repeat (3) step();
            end
        end
        drain_owners();
    endtask

    task automatic exercise_plant();
        bit target;
        target = !plant_neighbor;
        $display("TX_PLANT_WITNESS name=%s neighbor=%0b", plant_witness, plant_neighbor);
        case (plant_witness)
            "winner": if (target) idle_rotation(); else plant_frame(0, 60, 0, 1, 0, 0, 0);
            "cursor-gap": plant_frame(target ? 0 : ports-1, 60, 0, 1, 0, 0, 0);
            "binding-edge", "offer-late", "offer-early", "last-beat":
                plant_frame(0, 60, 0, 1, 0, 0, target);
            "route-early", "route-late", "capture-slot", "capture-bubble":
                plant_frame(target ? 0 : 1, 60, 0, 1, 0, 0, 0);
            "physical-slot": plant_frame(0, 60, target ? 1 : 0, 1, 0, 0, 0);
            "issue-full", "retire-credit":
                if (target) full_and_handoff(); else plant_frame(0, 64, 0, 1, 0, 0, 0);
            "final-link", "early-descriptor":
                plant_frame(0, target ? 65 : 64, 0, 1, 0, 0, 0);
            "final-keep": plant_frame(0, target ? 60 : 64, 0, 1, 0, 0, 0);
            "stall-valid": plant_frame(0, 60, 0, !target, 0, 0, 0);
            "stalled-return": plant_frame(0, 60, 0, !target, target, 0, 0);
            "stale-reset": begin
                plant_frame(0, 60, 0, 1, 0, target, 0);
                if (plant_neighbor) restart();
                plant_frame(0, 60, 2, 1, 0, 0, 0);
            end
            default: `uvm_fatal("INVALID_PLANT_WITNESS", plant_witness)
        endcase
    endtask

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
        bind_at_fifteen();
        exchange_witness(0);
        exchange_witness(1);
        promotion_with_capture(0);
        promotion_with_capture(1);
        link_overlap_and_reuse();
        reset_witnesses();
        idle_rotation();
    endtask

    task automatic native_cleanup_overlap();
        cell_id_t first, second, tx_address;
        desc_id_t scratch;
        scratch = desc_id_t'(2*ports);
        for (int bit_index = 0; (1 << bit_index) < capacity; bit_index++) begin
            int lane;
            lane = bit_index % ports;
            first = cell_id_t'(1 << bit_index);
            second = cell_id_t'(capacity-1) ^ first;
            tx_address = '0;
            pins.ready = '0;
            pins.write_cell = '{1, first, payload(bit_index, 0), scratch, 5'd0, 1'b0, '0};
            step();
            pins.write_cell = '{1, second, payload(bit_index, 1), scratch, 5'd1, 1'b1, first};
            step();
            pins.write_cell = '{1, tx_address, payload(255-bit_index, 0), 8'(lane), 5'd0, 1'b0, '0};
            step();
            pins.binding[lane] = '{1, 8'(lane), tx_address, 5'd1,
                '{2'((lane+1)%ports), 2'(lane), 2'(bit_index), 16'd64, 16'(bit_index), 2'd1, 1'b0}};
            commit_bindings();
            until_remaining(lane, 1);
            pins.abort_lookup = '{1, first, '0};
            pins.cleanup = '{1, 0, first, scratch, 4'd0};
            step();
            if (!bus.sampled.stream.accept[lane].frame_final)
                `uvm_fatal("NATIVE_CLEANUP_OVERLAP", "Cleanup did not coincide with an accepted TX final")
            pins.cleanup = '{1, 1, second, scratch, 4'd0};
            step();
            drain_owners();
        end
        $display("TX_NATIVE_WITNESS cleanup_address_and_tx_final");
    endtask

    virtual task exercise();
        if (plant_witness != "") exercise_plant();
        else if (length_sweep) begin
            for (int length = 60; length <= max_length; length++)
                frame_witness(length, 1, length);
        end else begin
            run_directed();
            if ($test$plusargs("TX_NATIVE_CLOSURE")) native_cleanup_overlap();
        end
        drain_owners();
    endtask

    virtual task body();
        if (!$cast(agents, m_sequencer))
            `uvm_fatal("CONFIG", "Virtual sequencer missing")
        producer = new();
        sink = new();
        reset_actor = new();
        ram_actor = new();
        producer.set_sequencer(agents.producer);
        sink.set_sequencer(agents.sink);
        reset_actor.set_sequencer(agents.reset_agent);
        if (agents.ram != null) ram_actor.set_sequencer(agents.ram);
        active_edges = 0;
        restart(stage == 2 && $test$plusargs("TX_NATIVE_TARGETS"));
        exercise();
        pins.finish = 1;
        step();
    endtask
endclass
