class memory_tx_service_sequence extends memory_tx_random_sequence;
    string service_mode;
    int length_files[MAX_PORTS];
    int packet_index[MAX_PORTS], next_length[MAX_PORTS];
    int packet_mix[8] = '{60, 65, 1536, 64, 129, 1518, 61, 513};

    virtual function int selected_length(int port_id);
        case (service_mode)
            "60": return 60;
            "65": return 65;
            "1536": return 1536;
            "mix": return packet_mix[packet_index[port_id] % 8];
            default: return next_length[port_id];
        endcase
    endfunction

    virtual function int source_for(int port_id);
        return (port_id + ports - 1) % ports;
    endfunction

    task automatic service_edge(bit supplying);
        int live_per_port[MAX_PORTS];
        int port_id, request, id, status;
        check(edge_choices.randomize() == 1, "SERVICE_RANDOMIZE");
        pins.ready = '1;
        if (supplying && service_mode == "independent") begin
            // Lane zero has periodic bounded backpressure. Other sinks
            // remain ready and their observations are measured separately.
            pins.ready[0] = cycle % 31 >= 9;
        end
        if (supplying) begin
            for (int i = 0; i < descriptor_count; i++)
                if (frames[i].state != AVAILABLE)
                    live_per_port[frames[i].binding.metadata.egress_id]++;
            for (int offset = 0; offset < ports; offset++) begin
                port_id = (offset + cycle) % ports;
                if (live_per_port[port_id] >= 3) continue;
                id = arrival(port_id);
                if (id == -1) continue;
                packet_index[port_id]++;
                if (service_mode == "independent") begin
                    status = $fscanf(length_files[source_for(port_id)], "%d", request);
                    check(status == 1 && request inside {60,64,65,72,129,1536}, "SERVICE_LENGTH_FILE");
                    next_length[port_id] = request;
                end
            end
        end
        for (int candidate = 0; candidate < descriptor_count; candidate++) begin
            if (frames[candidate].state != PUBLICATION) continue;
            extra_pins.publication = frames[candidate].binding;
            break;
        end
        select_write(-1);
        step();
        observe_progress();
        cycle++;
    endtask

    virtual task exercise();
        string prefix;
        int status;
        check(stage == 2 && ports == 4, "SERVICE_BOUNDARY");
        descriptor_count = 256;
        frame_choices = new();
        edge_choices = new();
        frame_choices.srandom($urandom());
        edge_choices.srandom($urandom());
        clear_allocator();
        if (service_mode == "independent") begin
            check($value$plusargs("TX_SERVICE_LENGTHS=%s", prefix), "MISSING_SERVICE_LENGTHS");
            for (int ingress = 0; ingress < ports; ingress++) begin
                length_files[ingress] = $fopen($sformatf("%s-%0d.txt", prefix, ingress), "r");
                check(length_files[ingress] != 0, "MISSING_SERVICE_LENGTH_FILE");
                status = $fscanf(length_files[ingress], "%d", next_length[(ingress+1)%ports]);
                check(status == 1, "SERVICE_LENGTH_FILE");
            end
        end
        repeat (SERVICE_WARMUP + SERVICE_EDGES) service_edge(1);
        while (outstanding_frames != 0) service_edge(0);
        repeat (2) service_edge(0);
        check(held_cells == 0 && $countones(free_cells) == capacity && written_cells == '0,
              "SERVICE_DRAIN");
        foreach (length_files[ingress])
            if (length_files[ingress] != 0) $fclose(length_files[ingress]);
    endtask
endclass

// Dense captured beats are serviced one edge later. The byte image of a
// frame is generated on admission and materialized only when a staged cell
// reaches the scalar write port. The independent producer ledger checks
// publication, serialization and retirement using that image.
class memory_tx_balanced_sequence extends memory_tx_service_sequence;
    int captured_beats[MAX_PORTS], capture_index[MAX_PORTS], capture_beat[MAX_PORTS];
    int capture_packets[MAX_PORTS], serviced_input[MAX_PORTS], capture_stalls[MAX_PORTS];
    int assembling[MAX_PORTS], assembly_beats[MAX_PORTS];
    int staged[MAX_PORTS][$];
    int write_position;
    int publish_id = -1;

    virtual function int selected_length(int port_id);
        return packet_mix[packet_index[port_id] % 8];
    endfunction

    virtual function logic [1:0] selected_class();
        return 2'd0;
    endfunction

    task automatic balanced_edge(bit supplying);
        int lane, write_lane, next_publish, id, last_beat;
        check(edge_choices.randomize() == 1, "SERVICE_RANDOMIZE");
        pins.ready = '1;
        write_lane = -1;
        next_publish = -1;
        if (publish_id >= 0) extra_pins.publication = frames[publish_id].binding;

        for (int offset = 0; offset < ports; offset++) begin
            lane = (write_position + offset) % ports;
            if (staged[lane].size() == 0) continue;
            write_lane = lane;
            id = staged[lane].pop_front();
            select_write(id);
            if (frames[id].produced + 1 == int'(frames[id].binding.cells))
                next_publish = id;
            break;
        end
        for (int ingress = 0; ingress < ports; ingress++)
            extra_pins.service_staged[(ingress+1)%ports] =
                staged[ingress].size() != 0 || ingress == write_lane;
        if (write_lane >= 0) write_position = (write_lane + 1) % ports;

        for (int ingress = 0; ingress < ports; ingress++) begin
            // A partial assembly already owns one staging position.
            // A pre-edge write pop may free a position for this beat.
            if (captured_beats[ingress] > 0 &&
                (assembly_beats[ingress] % 8 != 0 || staged[ingress].size() < 4)) begin
                id = assembling[ingress];
                if (id < 0) begin
                    lane = (ingress + 1) % ports;
                    id = arrival(lane);
                    if (id >= 0) begin
                        assembling[ingress] = id;
                        packet_index[lane]++;
                    end
                end
                if (id >= 0) begin
                    captured_beats[ingress]--;
                    serviced_input[ingress]++;
                    assembly_beats[ingress]++;
                    last_beat = (int'(frames[id].binding.metadata.length) + 7) / 8;
                    if (assembly_beats[ingress] % 8 == 0 || assembly_beats[ingress] == last_beat)
                        staged[ingress].push_back(id);
                    if (assembly_beats[ingress] == last_beat) begin
                        assembly_beats[ingress] = 0;
                        assembling[ingress] = -1;
                    end
                end
            end
            if (!supplying && capture_beat[ingress] == 0) continue;
            if (captured_beats[ingress] < 2) begin
                captured_beats[ingress]++;
                capture_beat[ingress]++;
                last_beat = (packet_mix[capture_index[ingress] % 8] + 7) / 8;
                if (capture_beat[ingress] == last_beat) begin
                    capture_beat[ingress] = 0;
                    capture_index[ingress]++;
                    capture_packets[ingress]++;
                end
            end else if (cycle >= SERVICE_WARMUP && cycle < SERVICE_WARMUP + SERVICE_EDGES)
                capture_stalls[ingress]++;
        end

        step();
        observe_progress();
        publish_id = next_publish;
        cycle++;
    endtask

    function automatic bit queue_drained();
        for (int ingress = 0; ingress < ports; ingress++)
            if (captured_beats[ingress] != 0 || capture_beat[ingress] != 0 ||
                assembling[ingress] >= 0 || staged[ingress].size() != 0) return 0;
        return outstanding_frames == 0 && publish_id < 0;
    endfunction

    virtual task exercise();
        check(stage == 2 && ports == 4, "SERVICE_BOUNDARY");
        descriptor_count = 256;
        frame_choices = new();
        edge_choices = new();
        frame_choices.srandom($urandom());
        edge_choices.srandom($urandom());
        clear_allocator();
        foreach (assembling[ingress]) assembling[ingress] = -1;
        repeat (SERVICE_WARMUP + SERVICE_EDGES) balanced_edge(1);
        while (!queue_drained()) balanced_edge(0);
        repeat (2) balanced_edge(0);
        check(held_cells == 0 && $countones(free_cells) == capacity && written_cells == '0',
              "SERVICE_DRAIN");
        for (int ingress = 0; ingress < ports; ingress++) begin
            check(capture_packets[ingress] == packet_index[(ingress+1)%ports], "SERVICE_INPUT_DRAIN");
            $display("TX_BALANCED_INGRESS ingress=%0d captured_frames=%0d serviced_beats=%0d backpressured_measure_edges=%0d",
                     ingress, capture_packets[ingress], serviced_input[ingress], capture_stalls[ingress]);
        end
    endtask
endclass
