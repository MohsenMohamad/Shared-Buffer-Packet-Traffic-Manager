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
