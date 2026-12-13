bit [1023:0] pool_free_cells, pool_retired_cells;
bit [255:0] pool_free_desc, pool_retired_desc;
int pool_held[16];
int pool_owner_credits[256];
int pool_owner_qid[256];
bit all_returns_and_cleanup, sparse_returns, reserve_and_allocate, cell_reuse, desc_reuse;
bit [1023:0] pool_released_last_edge;
desc_id_t pool_released_owner[1024];
bit early_live_frame_reuse;
bit pool_full_prefetch, pool_live_promotion, pool_lookup_overlap, pool_cancelled_route;

function automatic void reset_pool();
    pool_free_cells = '0;
    pool_free_desc = '0;
    pool_retired_cells = '0;
    pool_retired_desc = '0;
    pool_released_last_edge = '0;
    foreach (pool_held[qid]) pool_held[qid] = 0;
    foreach (pool_owner_credits[id]) pool_owner_credits[id] = 0;
    for (int address = 0; address < model.cells; address++) pool_free_cells[address] = 1;
    for (int id = 0; id < model.descriptors; id++) pool_free_desc[id] = 1;
endfunction

function automatic bit pool_counts_match(pool_credits_t observed);
    int held_total;
    held_total = 0;
    foreach (pool_held[qid]) begin
        if (int'(observed.held[qid]) != pool_held[qid]) return 0;
        held_total += pool_held[qid];
    end
    return int'(observed.cells) == $countones(pool_free_cells) &&
        int'(observed.descriptors) == $countones(pool_free_desc) &&
        int'(observed.unreserved) == model.cells - held_total &&
        int'(observed.reserved) == $countones(pool_free_cells) - model.cells + held_total;
endfunction

function automatic string check_pool(expectation_t expected);
    bit [255:0] grants;
    bit [1023:0] released;
    return_t returned;
    int held_total, reserved, requested, id, qid, credit, returns_count;
    bit accept_write;
    if (!pool_pins.connected) return "MISSING_POOL_PINS";
    if (!batch.caller.reset_n && pending_reset_phases[2]) pool_cancelled_route = 1;
    if (!batch.caller.reset_n) reset_pool();
    if (pool_pins.ready && !pool_counts_match(pool_pins.before_edge))
        return "POOL_PREEDGE_CREDIT";
    held_total = 0;
    foreach (pool_held[q]) held_total += pool_held[q];
    reserved = $countones(pool_free_cells) - model.cells + held_total;
    accept_write = pool_pins.ready && pool_pins.write_offer && reserved > 0;
    if (pool_pins.write_accept !== accept_write) return "POOL_WRITE_ACCEPT";
    if (accept_write && (!pool_free_cells[pool_pins.write_id] ||
        int'(pool_pins.write_id) >= model.cells || !allocated_write.present ||
        allocated_write.address != pool_pins.write_id ||
        pool_free_desc[allocated_write.desc])) return "POOL_WRITE_ID";
    if (accept_write && pool_released_last_edge[pool_pins.write_id]) begin
        for (int lane = 0; lane < model.ports; lane++)
            early_live_frame_reuse |= batch.caller.active_owner[lane].present &&
                batch.caller.active_owner[lane].desc == pool_released_owner[pool_pins.write_id] &&
                allocated_write.desc != batch.caller.active_owner[lane].desc;
    end
    grants = '0;
    requested = 0;
    for (int lane = 0; lane < model.ports; lane++) begin
        if (!pool_pins.request.reserve[lane]) continue;
        id = int'(pool_pins.grant_desc[lane]);
        qid = int'(pool_pins.request.qid[lane]);
        credit = int'(pool_pins.request.cells[lane]);
        requested += credit;
        if (!pool_pins.ready || id >= model.descriptors || !pool_free_desc[id] || grants[id])
            return "POOL_GRANT_DESCRIPTOR";
        if (credit < 1 || qid >= 4*model.ports || requested > model.cells - held_total)
            return "POOL_RESERVATION_PREMISE";
        grants[id] = 1;
    end

    released = '0;
    returns_count = 0;
    for (int lane = 0; lane <= model.ports; lane++) begin
        returned = expected.returns[lane];
        if (!returned.cell_return && !returned.desc_return) continue;
        id = int'(returned.desc);
        qid = int'(returned.qid);
        if (pool_free_desc[id] || qid != pool_owner_qid[id]) return "POOL_RETURN_OWNER";
        if (returned.cell_return) begin
            if (pool_free_cells[returned.address] || released[returned.address])
                return "POOL_RETURN_CELL_ID";
            released[returned.address] = 1;
            pool_released_owner[returned.address] = returned.desc;
            if (lane < model.ports) returns_count++;
        end
        credit = lane < model.ports ? 1 :
                 (returned.desc_return ? pool_owner_credits[id] : 0);
        if (lane == model.ports && int'(pool_pins.request.cleanup_release) != credit)
            return "POOL_CLEANUP_CREDIT";
        pool_owner_credits[id] -= credit;
        pool_held[qid] -= credit;
        if (pool_owner_credits[id] < 0 || pool_held[qid] < 0) return "POOL_RETURN_CREDIT";
        if (returned.desc_return) begin
            if (pool_owner_credits[id] != 0) return "POOL_DESCRIPTOR_CREDIT";
            pool_free_desc[id] = 1;
            pool_retired_desc[id] = 1;
        end
    end
    for (int lane = 0; lane < model.ports; lane++) begin
        if (!pool_pins.request.reserve[lane]) continue;
        id = int'(pool_pins.grant_desc[lane]);
        qid = int'(pool_pins.request.qid[lane]);
        credit = int'(pool_pins.request.cells[lane]);
        desc_reuse |= pool_retired_desc[id];
        pool_free_desc[id] = 0;
        pool_owner_qid[id] = qid;
        pool_owner_credits[id] = credit;
        pool_held[qid] += credit;
    end
    if (accept_write) begin
        cell_reuse |= pool_retired_cells[pool_pins.write_id];
        pool_free_cells[pool_pins.write_id] = 0;
    end
    pool_free_cells |= released;
    pool_retired_cells |= released;
    pool_released_last_edge = released;
    if (pool_pins.ready && !pool_counts_match(pool_pins.after_edge))
        return "POOL_MERGED_DELTA";
    all_returns_and_cleanup |= returns_count == model.ports &&
                               expected.returns[model.ports].cell_return;
    sparse_returns |= returns_count > 0 && returns_count < model.ports &&
                      expected.returns[model.ports].cell_return;
    reserve_and_allocate |= accept_write && pool_pins.request.reserve != '0;
    pool_lookup_overlap |= batch.memory.issue.lookup && batch.memory.abort_lookup.present;
    for (int lane = 0; lane < model.ports; lane++) begin
        int occupied;
        occupied = 0;
        for (int slot = 0; slot < SLOT_COUNT; slot++) begin
            occupied += int'(physical_slots[lane][slot].before_edge.state != FREE);
            pool_live_promotion |= expected.returns[lane].desc_return &&
                batch.caller.next_owner[lane].present &&
                physical_slots[lane][slot].before_edge.state != FREE &&
                physical_slots[lane][slot].before_edge.desc == batch.caller.next_owner[lane].desc;
        end
        pool_full_prefetch |= occupied == SLOT_COUNT;
    end
    return "";
endfunction

function automatic void finish_pool();
    require($countones(pool_free_cells) == model.cells &&
            $countones(pool_free_desc) == model.descriptors, "POOL_RECOVERY");
    foreach (pool_held[qid]) require(pool_held[qid] == 0, "POOL_HELD_AT_DRAIN");
    require(all_returns_and_cleanup, "POOL_ALL_TX_PLUS_CLEANUP");
    require(sparse_returns, "POOL_SPARSE_TX_PLUS_CLEANUP");
    require(reserve_and_allocate, "POOL_RESERVE_AND_ALLOCATE");
    require(cell_reuse && desc_reuse, "POOL_REUSE");
    require(early_live_frame_reuse, "POOL_EARLY_REUSE");
    $display("TX_POOLED_WITNESSES full=%0b promotion=%0b lookup_overlap=%0b reset_route=%0b",
        pool_full_prefetch, pool_live_promotion, pool_lookup_overlap, pool_cancelled_route);
    require(pool_full_prefetch && pool_live_promotion && pool_lookup_overlap && pool_cancelled_route,
            "POOL_PREFETCH_LOOKUP_AND_RESET");
    $display("MEMORY_TX_POOLED_PASS all_tx_cleanup=1 sparse_cleanup=1 reserve_allocate=1 reuse=1 early=1");
endfunction
