class memory_tx_frame_choices;
    rand int unsigned length;
    rand bit [1:0] traffic_class, original_ecn, shape;
    rand bit mark;
    rand bit [15:0] tag;
    rand bit [63:0] data_key;
    rand bit [9:0] cell_ticket;
    int minimum = 60, maximum = 1536;

    constraint legal {
        length inside {[minimum:maximum]};
        if (mark) original_ecn inside {1, 2};
    }
endclass

class memory_tx_edge_choices;
    rand bit [MAX_PORTS-1:0] arrival, ready, bind_now;
    rand bit [MAX_PORTS-1:0] stall;
    rand bit [9:0] select_id;
    rand bit [7:0] reset_ticket;
endclass

class memory_tx_random_sequence extends memory_tx_sequence;
    typedef enum bit [2:0] {AVAILABLE, WRITING, PUBLICATION, QUEUED, BOUND} frame_state_t;

    typedef struct packed {
        frame_state_t state;
        binding_t binding;
        cell_id_t [23:0] chain;
        logic [63:0] data_key;
        int produced, accepted, sequence_number;
    } allocated_frame_t;

    memory_tx_frame_choices frame_choices;
    memory_tx_edge_choices edge_choices;
    allocated_frame_t frames[256];
    bit [1023:0] free_cells, written_cells;
    int active[MAX_PORTS], successor[MAX_PORTS];
    int outstanding_frames, held_cells, caller_published, caller_admitted;
    int canceled_frames, canceled_cells, last_reset_edge;
    int unsigned fingerprint;
    int cycle, next_sequence, writer_start;
    int one_port, latest_cell, latest_desc, latest_cell_edge, latest_desc_edge;
    int reuse_hint_desc, reuse_hint_cell;
    bit [15:0] reuse_hint_tag;
    cell_data_t reuse_hint_word;
    bit need_reset_reuse, injected, idle_toggled;
    workload_t workload;
    write_fault_t fault;
    int descriptor_count;

    function new(string name = "memory_tx_random_sequence");
        super.new(name);
    endfunction

    function automatic void check(bit passed, string detector);
        if (!passed) `uvm_fatal(detector, $sformatf("Caller cycle %0d", cycle))
    endfunction

    function automatic void clear_allocator();
        foreach (frames[id]) frames[id] = '0;
        foreach (active[port_id]) begin
            active[port_id] = -1;
            successor[port_id] = -1;
        end
        free_cells = '0;
        for (int address = 0; address < capacity; address++) free_cells[address] = 1;
        written_cells = '0;
        outstanding_frames = 0;
        held_cells = 0;
        latest_cell = -1;
        latest_desc = -1;
        latest_cell_edge = -1;
        latest_desc_edge = -1;
        writer_start = 0;
    endfunction

    function automatic cell_data_t make_data(logic [63:0] key, int index);
        cell_data_t word_data;
        for (int lane = 0; lane < 8; lane++)
            word_data[64*lane +: 64] = (key ^ (64'hb17204d65893cadf * 64'(index+1))) +
                64'(17*lane + 3*index);
        return word_data;
    endfunction

    function automatic int select_descriptor();
        int candidate;
        if (need_reset_reuse) return reuse_hint_desc;
        if (latest_desc >= 0 && frames[latest_desc].state == AVAILABLE &&
            (cycle - latest_desc_edge <= 3 || edge_choices.select_id[0])) return latest_desc;
        for (int i = 0; i < descriptor_count; i++) begin
            candidate = (int'(edge_choices.select_id) + i) % descriptor_count;
            if (frames[candidate].state == AVAILABLE) return candidate;
        end
        return -1;
    endfunction

    function automatic bit select_chain(int count, output cell_id_t [23:0] chain);
        bit [1023:0] available;
        int base, address, selected;
        bit fits;
        chain = '0;
        available = free_cells;
        selected = 0;
        if (need_reset_reuse) begin
            chain[0] = cell_id_t'(reuse_hint_cell);
            available[reuse_hint_cell] = 0;
            selected = 1;
        end else if (latest_cell >= 0 && cycle == latest_cell_edge+1 &&
                     available[latest_cell] && frame_choices.shape[0]) begin
            chain[0] = cell_id_t'(latest_cell);
            available[latest_cell] = 0;
            selected = 1;
        end else if (frame_choices.shape == 3 && count > 1 && available[capacity-1] &&
                     available[0]) begin
            chain[0] = cell_id_t'(capacity-1);
            chain[1] = 0;
            available[capacity-1] = 0;
            available[0] = 0;
            selected = 2;
        end else if (frame_choices.shape < 2) begin
            for (int i = 0; i < capacity; i++) begin
                base = (int'(frame_choices.cell_ticket) + i) % capacity;
                if (base + count > capacity) continue;
                fits = 1;
                for (int offset = 0; offset < count; offset++)
                    fits &= available[base + offset];
                if (!fits) continue;
                for (int offset = 0; offset < count; offset++)
                    chain[offset] = cell_id_t'(base +
                        (frame_choices.shape == 0 ? offset : count-1-offset));
                return 1;
            end
        end
        // The odd stride searches a complete profile-sized address set.
        for (int i = 0; i < capacity && selected < count; i++) begin
            address = (int'(frame_choices.cell_ticket) + 5*i) % capacity;
            if (!available[address]) continue;
            chain[selected++] = cell_id_t'(address);
            available[address] = 0;
        end
        return selected == count;
    endfunction

    virtual function int selected_length(int port_id);
        return int'(frame_choices.length);
    endfunction

    virtual function int source_for(int port_id);
        return (int'(edge_choices.select_id) + port_id) % ports;
    endfunction

    virtual function logic [1:0] selected_class();
        return frame_choices.traffic_class;
    endfunction

    function automatic int arrival(int port_id);
        int id, count, length;
        cell_id_t [23:0] chain;
        binding_t owner;
        id = select_descriptor();
        if (id < 0 || held_cells >= capacity) return -1;
        frame_choices.minimum = 60;
        frame_choices.maximum = max_length;
        if (workload == SATURATED && capacity == 16) begin
            frame_choices.minimum = 129;
            frame_choices.maximum = 184;
        end else if (workload == SATURATED && capacity != 16)
            frame_choices.minimum = 385;
        check(frame_choices.randomize() == 1, "FRAME_RANDOMIZE");
        length = selected_length(port_id);
        count = (length + 63) / 64;
        if (held_cells + count > capacity || !select_chain(count, chain)) return -1;
        check(frames[id].state == AVAILABLE, "CALLER_DESCRIPTOR_OVERLAP");
        for (int index = 0; index < count; index++) begin
            check(free_cells[chain[index]], "CALLER_CELL_OVERLAP");
            free_cells[chain[index]] = 0;
        end
        held_cells += count;
        owner = '{1, desc_id_t'(id), chain[0], 5'(count),
            '{2'(source_for(port_id)), 2'(port_id),
              selected_class(), 16'(length),
              need_reset_reuse ? reuse_hint_tag :
                  (frame_choices.tag[0] ? 16'h5555 : frame_choices.tag),
              frame_choices.original_ecn, frame_choices.mark}};
        if (need_reset_reuse && make_data(frame_choices.data_key, 0) == reuse_hint_word)
            frame_choices.data_key ^= 64'h1;
        frames[id] = '{WRITING, owner, chain, frame_choices.data_key, 0, 0, next_sequence++};
        extra_pins.arrivals[port_id] = owner;
        caller_admitted++;
        outstanding_frames++;
        need_reset_reuse = 0;
        fingerprint = (fingerprint * 16777619) ^ frame_choices.data_key[31:0] ^
                      int'(owner.metadata.length) ^ int'(owner.metadata.tag_value);
        return id;
    endfunction

    function automatic void offer_bindings();
        int best, remaining;
        for (int port_id = 0; port_id < ports; port_id++) begin
            if (successor[port_id] >= 0) continue;
            remaining = active[port_id] < 0 ? 0 :
                (int'(frames[active[port_id]].binding.metadata.length)+7)/8 -
                    frames[active[port_id]].accepted;
            if (remaining > 16 ||
                (remaining > 1 && !edge_choices.bind_now[port_id] &&
                 workload != SATURATED)) continue;
            best = -1;
            for (int id = 0; id < descriptor_count; id++) begin
                if (frames[id].state != QUEUED ||
                    int'(frames[id].binding.metadata.egress_id) != port_id) continue;
                if (best < 0 || frames[id].sequence_number < frames[best].sequence_number)
                    best = id;
            end
            if (best >= 0) pins.binding[port_id] = frames[best].binding;
        end
    endfunction

    function automatic bit focused_ready(int port_id);
        int id, next_beat, length;
        id = active[port_id];
        if (id < 0) return 1;
        length = int'(frames[id].binding.metadata.length);
        next_beat = frames[id].accepted + 1;
        if (cycle % 97 < 24) return 0;
        if ((next_beat % 8 == 0 || next_beat == (length + 7)/8) && cycle % 8 != 0)
            return 0;
        return 1;
    endfunction

    function automatic void select_write(int priority_id);
        int id, position, valid_bytes, candidate;
        cell_id_t address;
        id = priority_id;
        if (id < 0) begin
            for (int index = 0; index < descriptor_count; index++) begin
                candidate = (writer_start + index) % descriptor_count;
                if (frames[candidate].state != WRITING) continue;
                id = candidate;
                break;
            end
        end
        if (id < 0) return;
        position = frames[id].produced;
        address = frames[id].chain[position];
        valid_bytes = int'(frames[id].binding.metadata.length) - position*64;
        if (valid_bytes > 64) valid_bytes = 64;
        pins.write_cell = '{1, address, make_data(frames[id].data_key, position),
            desc_id_t'(id), 5'(position), position != 0,
            position == 0 ? cell_id_t'(0) : frames[id].chain[position-1]};
        extra_pins.valid_bytes = 7'(valid_bytes);
        writer_start = (id + 1) % descriptor_count;
        if (fault == LIVE_CELL_FAULT && !injected && cycle > 32) begin
            for (int port_id = 0; port_id < ports; port_id++) begin
                candidate = active[port_id];
                if (candidate < 0 || candidate == id) continue;
                address = frames[candidate].chain[frames[candidate].accepted/8];
                if (!written_cells[address]) continue;
                pins.write_cell.address = address;
                extra_pins.fault = fault;
                injected = 1;
                break;
            end
        end else if (fault inside {WRITE_BYTE_FAULT, WRITE_ADDRESS_FAULT} &&
                     !injected && cycle > 32) begin
            extra_pins.fault = fault;
            injected = 1;
        end
    endfunction

    function automatic void retire(int port_id);
        allocated_frame_t frame;
        return_t returned;
        int id, beat, length;
        bit cell_final, frame_final, accepted;
        id = active[port_id];
        returned = bus.sampled.stream.returns[port_id];
        accepted = bus.sampled.stream.offer[port_id].valid && bus.sampled.caller.ready[port_id];
        cell_final = 0;
        frame_final = 0;
        if (accepted) begin
            check(id >= 0, "CALLER_ACCEPT_WITHOUT_OWNER");
            frame = frames[id];
            beat = frame.accepted + 1;
            length = int'(frame.binding.metadata.length);
            frame_final = beat == (length + 7)/8;
            cell_final = frame_final || beat % 8 == 0;
            check(bus.sampled.stream.offer[port_id].last == frame_final, "CALLER_LAST");
            frames[id].accepted++;
        end
        check(returned.cell_return == cell_final && returned.desc_return == frame_final,
              "CALLER_RETURN_TIMING");
        if (!cell_final) return;
        check(returned.desc == desc_id_t'(id) && returned.address == frame.chain[(beat-1)/8] &&
              returned.qid == {2'(port_id), frame.binding.metadata.traffic_class} &&
              !free_cells[returned.address] && written_cells[returned.address],
              "CALLER_RETURN_OWNER");
        free_cells[returned.address] = 1;
        written_cells[returned.address] = 0;
        held_cells--;
        latest_cell = int'(returned.address);
        latest_cell_edge = cycle;
        if (frame_final) begin
            frames[id] = '0;
            active[port_id] = successor[port_id];
            successor[port_id] = -1;
            outstanding_frames--;
            latest_desc = id;
            latest_desc_edge = cycle;
        end
    endfunction

    function automatic void observe_progress();
        int id;
        for (int port_id = 0; port_id < ports; port_id++) begin
            // Validate against the pre-edge owner before returning any address.
            retire(port_id);
            if (!bus.sampled.caller.binding[port_id].present) continue;
            id = int'(bus.sampled.caller.binding[port_id].desc);
            check(frames[id].state == QUEUED, "CALLER_BIND_WITHOUT_PUBLICATION");
            frames[id].state = BOUND;
            if (active[port_id] < 0) active[port_id] = id;
            else successor[port_id] = id;
        end
        if (bus.publication.present) begin
            id = int'(bus.publication.desc);
            frames[id].state = QUEUED;
            caller_published++;
        end
        if (bus.write_cell.present) begin
            id = int'(bus.write_cell.desc);
            written_cells[bus.write_cell.address] = 1;
            frames[id].produced++;
            if (frames[id].produced == int'(frames[id].binding.cells))
                frames[id].state = PUBLICATION;
        end
    endfunction

    task automatic traffic_edge(bit allow_arrivals);
        int id, urgent_writer;
        check(edge_choices.randomize() == 1, "EDGE_RANDOMIZE");
        ram_policy.override_idle = edge_choices.select_id[0];
        ram_policy.idle_data = {16{int'(edge_choices.select_id) ^ cycle}};
        urgent_writer = -1;
        for (int port_id = 0; port_id < ports; port_id++) begin
            pins.ready[port_id] = !allow_arrivals || (workload == SATURATED ?
                focused_ready(port_id) : edge_choices.ready[port_id] || !edge_choices.stall[port_id]);
            if (!allow_arrivals || (workload == SINGLE_EGRESS && port_id != one_port) ||
                (workload == SPARSE && (cycle % 193 > 6 || outstanding_frames > 0))) continue;
            if (!edge_choices.arrival[port_id] &&
                !(need_reset_reuse || (workload == SATURATED && outstanding_frames < ports)))
                continue;
            if (outstanding_frames >= 3*ports ||
                (workload == SINGLE_EGRESS && outstanding_frames >= 3)) continue;
            id = arrival(port_id);
            if (id >= 0 && (frames[id].chain[0] == cell_id_t'(latest_cell) ||
                            frames[id].chain[0] == cell_id_t'(reuse_hint_cell)))
                urgent_writer = id;
        end
        if (stage != 2) offer_bindings();
        for (int candidate = 0; candidate < descriptor_count; candidate++) begin
            if (frames[candidate].state != PUBLICATION) continue;
            extra_pins.publication = frames[candidate].binding;
            break;
        end
        select_write(urgent_writer);
        step();
        observe_progress();
        cycle++;
    endtask

    task automatic maybe_idle_or_reset();
        if (workload == SPARSE && outstanding_frames == 0 && cycle % 193 > 150 &&
            !idle_toggled) begin
            pins.running = 0;
            repeat (3) step();
            pins.running = 1;
            if (stage == 2) step();
            idle_toggled = 1;
        end
        if (cycle % 193 < 20) idle_toggled = 0;
        if (workload != RESET_FOCUSED || cycle - last_reset_edge < 77 ||
            !bus.sampled.memory.issue.present || edge_choices.reset_ticket[2:0] != 0) return;
        reuse_hint_desc = int'(bus.sampled.memory.issue.desc);
        reuse_hint_cell = int'(bus.sampled.memory.issue.address);
        reuse_hint_tag = frames[reuse_hint_desc].binding.metadata.tag_value;
        reuse_hint_word = make_data(frames[reuse_hint_desc].data_key,
                                    int'(bus.sampled.memory.issue.position));
        canceled_frames += outstanding_frames;
        canceled_cells += held_cells;
        need_reset_reuse = 1;
        last_reset_edge = cycle;
        clear_allocator();
        restart();
    endtask

    virtual task exercise();
        descriptor_count = ports == 2 ? 8 : 256;
        one_port = int'((seed >> 1) % ports);
        reuse_hint_cell = -1;
        frame_choices = new();
        edge_choices = new();
        // These roots come from the actual simulator process seed.
        frame_choices.srandom($urandom());
        edge_choices.srandom($urandom());
        clear_allocator();
        while (active_edges < minimum_edges) begin
            traffic_edge(1);
            maybe_idle_or_reset();
        end
        while (outstanding_frames != 0) traffic_edge(0);
        repeat (2) traffic_edge(0);
        check(held_cells == 0 && $countones(free_cells) == capacity && written_cells == '0,
              "CALLER_DRAIN");
        check(fault == NO_FAULT, "WRITE_FAULT_NOT_ACTIVATED");
        $display("TX_RANDOM_COUNTS workload=%s seed=%0d arrivals=%0d published=%0d canceled=%0d cells=%0d fingerprint=%08h",
            workload.name(), seed, caller_admitted, caller_published, canceled_frames,
            canceled_cells, fingerprint);
    endtask
endclass
