upstream_observation_t upstream;
binding_t reserved_owner[256];
binding_t next_publication;
bit published[256];
int bytes_remaining[256], cells_remaining[256];
int reserved_frames, completed_frames, reset_frames;
int reserved_bytes, delivered_bytes, reset_bytes;
int reserved_cells, released_cells, reset_cells;
write_fault_t expected_write_fault;
workload_t workload;
memory_tx_random_coverage random_coverage;

function automatic string check_write_pins();
    write_t allocated;
    allocated = batch.memory.write_cell;
    if (upstream.ram_write.enable != allocated.present) return "RAM_WRITE_ENABLE";
    if (!allocated.present) return "";
    if (upstream.ram_write.address !== allocated.address) return "RAM_WRITE_ADDRESS";
    for (int byte_id = 0; byte_id < int'(upstream.valid_bytes); byte_id++) begin
        if (upstream.ram_write.data[8*byte_id +: 8] !== allocated.data[8*byte_id +: 8])
            return "RAM_WRITE_BYTE";
    end
    return "";
endfunction

function automatic binding_t producer_owner(desc_id_t id);
    if (reserved_owner[id].present) return reserved_owner[id];
    for (int port_id = 0; port_id < model.ports; port_id++)
        if (upstream.arrivals[port_id].present && upstream.arrivals[port_id].desc == id)
            return upstream.arrivals[port_id];
    return '0;
endfunction

function automatic string check_producer();
    binding_t entry, owner;
    write_t allocated;
    bit [255:0] new_desc;
    int valid_bytes;
    new_desc = '0;
    if (workload == DIRECTED) return "";
    for (int port_id = 0; port_id < model.ports; port_id++) begin
        entry = upstream.arrivals[port_id];
        if (!entry.present) continue;
        if (int'(entry.desc) >= model.descriptors || reserved_owner[entry.desc].present ||
            new_desc[entry.desc] || int'(entry.first_cell) >= model.cells ||
            int'(entry.metadata.egress_id) != port_id ||
            int'(entry.metadata.length) < 60 || int'(entry.metadata.length) > model.max_length ||
            int'(entry.cells) != (int'(entry.metadata.length)+63)/64 ||
            (entry.metadata.mark_request && !(entry.metadata.original_ecn inside {1, 2})))
            return "PRODUCER_ADMISSION";
        new_desc[entry.desc] = 1;
    end
    if (upstream.publication !== next_publication) return "PUBLICATION_EDGE";
    for (int port_id = 0; port_id < model.ports; port_id++) begin
        entry = batch.caller.binding[port_id];
        if (entry.present && (!published[entry.desc] || reserved_owner[entry.desc] !== entry))
            return "PRODUCER_BINDING";
    end
    allocated = batch.memory.write_cell;
    if (!allocated.present) return "";
    owner = producer_owner(allocated.desc);
    valid_bytes = int'(owner.metadata.length) - int'(allocated.position)*64;
    if (valid_bytes > 64) valid_bytes = 64;
    if (!owner.present || published[owner.desc] ||
        int'(allocated.position) >= int'(owner.cells) ||
        (allocated.position == 0 && allocated.address != owner.first_cell) ||
        upstream.valid_bytes != 7'(valid_bytes)) return "PRODUCER_WRITE";
    return "";
endfunction

function automatic void update_producer(expectation_t expected);
    binding_t entry;
    write_t allocated;
    return_t returned;
    int id;
    if (workload == DIRECTED) return;
    for (int port_id = 0; port_id < model.ports; port_id++) begin
        entry = upstream.arrivals[port_id];
        if (entry.present) begin
            id = int'(entry.desc);
            reserved_owner[id] = entry;
            bytes_remaining[id] = int'(entry.metadata.length);
            cells_remaining[id] = int'(entry.cells);
            reserved_frames++;
            reserved_bytes += bytes_remaining[id];
            reserved_cells += cells_remaining[id];
        end
        if (expected.accept[port_id].beat) begin
            id = int'(model.ordered[port_id][0].binding.desc);
            bytes_remaining[id] -= $countones(expected.offer[port_id].keep);
            delivered_bytes += $countones(expected.offer[port_id].keep);
        end
        returned = expected.returns[port_id];
        if (returned.cell_return) begin
            cells_remaining[returned.desc]--;
            released_cells++;
        end
        if (returned.desc_return) begin
            require(bytes_remaining[returned.desc] == 0 && cells_remaining[returned.desc] == 0,
                    "PRODUCER_FRAME_DRAIN");
            reserved_owner[returned.desc] = '0;
            published[returned.desc] = 0;
            completed_frames++;
        end
    end
    if (upstream.publication.present) published[upstream.publication.desc] = 1;
    next_publication = '0;
    allocated = batch.memory.write_cell;
    if (allocated.present && int'(allocated.position)+1 == int'(reserved_owner[allocated.desc].cells))
        next_publication = reserved_owner[allocated.desc];
endfunction

function automatic void reset_producer();
    if (workload == DIRECTED) return;
    random_coverage.reset(model, reserved_owner);
    foreach (reserved_owner[id]) begin
        if (reserved_owner[id].present) begin
            reset_frames++;
            reset_bytes += bytes_remaining[id];
            reset_cells += cells_remaining[id];
        end
        reserved_owner[id] = '0;
        published[id] = 0;
        bytes_remaining[id] = 0;
        cells_remaining[id] = 0;
    end
    next_publication = '0;
endfunction

function automatic void producer_drain();
    if (workload == DIRECTED) return;
    foreach (reserved_owner[id]) require(!reserved_owner[id].present, "QUEUED_OWNER_AT_DRAIN");
    require(reserved_frames == completed_frames + reset_frames &&
            reserved_bytes == delivered_bytes + reset_bytes &&
            reserved_cells == released_cells + reset_cells && !next_publication.present,
            "PRODUCER_DRAIN");
    $display("TX_LEDGER frames=%0d/%0d/%0d bytes=%0d/%0d/%0d cells=%0d/%0d/%0d canceled_due=%0d",
             reserved_frames, completed_frames, reset_frames,
             reserved_bytes, delivered_bytes, reset_bytes,
             reserved_cells, released_cells, reset_cells, canceled_responses);
endfunction
