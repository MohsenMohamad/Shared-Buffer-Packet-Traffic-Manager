class memory_tx_random_coverage;
    random_bins_t hits;
    int cell_release[1024], desc_release[256];
    desc_id_t release_owner[1024];
    int release_epoch[1024], descriptor_epoch[256];
    binding_t reset_binding;
    cell_id_t reset_cell;
    cell_data_t reset_image;
    bit recovery_pending;
    bit prior_write;
    desc_id_t prior_writer;
    int no_read_edges;
    bit [2:0] chain_links[256];
    int arrivals[MAX_PORTS], binds[MAX_PORTS], transfers[MAX_PORTS], stalls[MAX_PORTS];
    int length_ranges[3], classes[4];

    covergroup checked_hazards with function sample(int hazard, int workload_kind);
        option.per_instance = 1;
        observed: coverpoint hazard { bins hazard_id[] = {[0:46]}; }
        workload: coverpoint workload_kind { bins kind[] = {[1:5]}; }
    endgroup

    function new();
        checked_hazards = new();
        foreach (cell_release[id]) cell_release[id] = -1;
        foreach (desc_release[id]) desc_release[id] = -1;
    endfunction

    function automatic void record(int hazard, workload_t workload);
        if (!hits[hazard]) checked_hazards.sample(hazard, int'(workload));
        hits[hazard] = 1;
    endfunction

    static function automatic random_bins_t required(int ports);
        random_bins_t mask;
        mask = '0;
        for (int i = 0; i <= 46; i++) mask[i] = 1;
        for (int port_id = ports; port_id < MAX_PORTS; port_id++) begin
            mask[15+port_id] = 0;
            mask[19+2*port_id] = 0;
            mask[20+2*port_id] = 0;
            mask[37+port_id] = 0;
        end
        return mask;
    endfunction

    function automatic int distance_bin(int age);
        if (age == 1) return 0;
        if (age <= 8) return 1;
        return 2;
    endfunction

    function automatic void reset(memory_tx_model model, binding_t owners[256]);
        issue_t latest;
        latest = model.due[0].route;
        if (latest.present) begin
            reset_binding = owners[latest.desc];
            reset_cell = latest.address;
            reset_image = model.image[latest.address];
            recovery_pending = 1;
        end
        foreach (cell_release[id]) cell_release[id] = -1;
        foreach (desc_release[id]) desc_release[id] = -1;
        foreach (chain_links[id]) chain_links[id] = '0;
        prior_write = 0;
        no_read_edges = 0;
    endfunction

    function automatic void observe_write(write_t write_cmd, memory_tx_model model,
                                          binding_t owner, workload_t workload_kind, int edge_id);
        int address, predecessor, old_id;
        if (!write_cmd.present) return;
        address = int'(write_cmd.address);
        predecessor = int'(write_cmd.predecessor);
        if (write_cmd.append) begin
            if (address == predecessor+1) begin
                record(0, workload_kind);
                chain_links[write_cmd.desc][0] = 1;
            end else if (address == predecessor-1) begin
                record(1, workload_kind);
                chain_links[write_cmd.desc][1] = 1;
            end else begin
                record(2, workload_kind);
                chain_links[write_cmd.desc][2] = 1;
            end
            if (address == 0 && predecessor == model.cells-1) record(3, workload_kind);
            if (prior_write && prior_writer != write_cmd.desc) record(4, workload_kind);
        end
        if (int'(write_cmd.position)+1 == int'(owner.cells)) begin
            case (chain_links[write_cmd.desc])
                3'b000: ;
                3'b001: record(44, workload_kind);
                3'b010: record(45, workload_kind);
                default: record(46, workload_kind);
            endcase
            chain_links[write_cmd.desc] = '0;
        end
        if (cell_release[address] >= 0) begin
            record(5+distance_bin(edge_id-cell_release[address]), workload_kind);
            old_id = int'(release_owner[address]);
            if (descriptor_epoch[old_id] == release_epoch[address]) begin
                foreach (model.ordered[port_id, role]) begin
                    if (model.ordered[port_id][role].binding.present &&
                        int'(model.ordered[port_id][role].binding.desc) == old_id)
                        record(8, workload_kind);
                end
            end
        end
        if (recovery_pending && write_cmd.desc == reset_binding.desc &&
            owner.metadata.tag_value == reset_binding.metadata.tag_value &&
            write_cmd.address == reset_cell && write_cmd.data != reset_image) begin
            record(33, workload_kind);
            if (workload_kind == RESET_FOCUSED) record(43, workload_kind);
            recovery_pending = 0;
        end
        prior_write = 1;
        prior_writer = write_cmd.desc;
    endfunction

    function automatic void observe(tx_edge_t batch, upstream_observation_t upstream,
                                    expectation_t expected, memory_tx_model model,
                                    binding_t owners[256], workload_t workload_kind,
                                    int edge_id);
        int arrived, bound, running_ports, occupancy, retiring, id;
        binding_t entry, written_owner;
        return_t returned;
        arrived = 0;
        bound = 0;
        running_ports = 0;
        retiring = 0;
        written_owner = owners[batch.memory.write_cell.desc];
        for (int p = 0; p < model.ports; p++) begin
            entry = upstream.arrivals[p];
            if (entry.present) begin
                id = int'(entry.desc);
                if (desc_release[id] >= 0)
                    record(9+distance_bin(edge_id-desc_release[id]), workload_kind);
                descriptor_epoch[id]++;
                arrivals[p]++;
                arrived++;
                classes[entry.metadata.traffic_class]++;
                if (entry.metadata.length <= 64) length_ranges[0]++;
                else if (entry.metadata.length <= 192) length_ranges[1]++;
                else length_ranges[2]++;
                if (workload_kind == SINGLE_EGRESS) record(37+p, workload_kind);
                for (int peer = 0; peer < model.ports; peer++)
                    if (peer != p && model.ordered[peer][0].binding.present) begin
                        record(12, workload_kind);
                        if (workload_kind == MIXED) record(34, workload_kind);
                    end
                if (entry.desc == batch.memory.write_cell.desc) written_owner = entry;
            end

            if (batch.caller.binding[p].present) begin
                binds[p]++;
                bound++;
            end
            if (expected.accept[p].beat) transfers[p]++;
            if (expected.offer[p].valid && !batch.caller.ready[p]) stalls[p]++;
            if (model.ordered[p][0].binding.present) begin
                running_ports++;
                record(19+2*p+int'(model.ordered[p][1].binding.present), workload_kind);
            end
            occupancy = SLOT_COUNT-$countones(model.free_slots(p));
            if (occupancy > 0) record(26+occupancy, workload_kind);
            if (occupancy == 6 && workload_kind == SATURATED) record(35, workload_kind);
            returned = expected.returns[p];
            if (returned.cell_return) retiring++;
        end
        observe_write(batch.memory.write_cell, model, written_owner, workload_kind, edge_id);
        for (int p = 0; p < model.ports; p++) begin
            returned = expected.returns[p];
            if (returned.cell_return) begin
                cell_release[returned.address] = edge_id;
                release_owner[returned.address] = returned.desc;
                release_epoch[returned.address] = descriptor_epoch[returned.desc];
            end
            if (returned.desc_return) desc_release[returned.desc] = edge_id;
        end
        if (arrived > 1) record(13, workload_kind);
        if (bound > 1) record(14, workload_kind);
        if (running_ports > 0) record(14+running_ports, workload_kind);
        if (retiring > 1 && workload_kind == SATURATED) record(36, workload_kind);
        if (workload_kind == SPARSE) begin
            if (batch.caller.running && expected.requesters == '0) no_read_edges++;
            else no_read_edges = 0;
            if (no_read_edges >= 8) record(41, workload_kind);
            if (batch.caller.reset_n && batch.caller.initialized && !batch.caller.running &&
                edge_id > 4) record(42, workload_kind);
        end
    endfunction

    function automatic void report(workload_t workload_kind, int seed);
        $display("TX_RANDOM_BINS workload=%s seed=%0d vector=%h arrivals=%p binds=%p beats=%p stalls=%p lengths=%p classes=%p",
            workload_kind.name(), seed, hits, arrivals, binds, transfers, stalls, length_ranges, classes);
    endfunction
endclass
