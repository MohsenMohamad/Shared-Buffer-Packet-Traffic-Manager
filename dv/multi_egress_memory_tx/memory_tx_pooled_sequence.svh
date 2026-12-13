class memory_tx_pooled_sequence extends memory_tx_sequence;
    desc_id_t [MAX_PORTS-1:0] ids;
    int descriptor_lengths[MAX_PORTS];
    cell_id_t tails[MAX_PORTS];

    task automatic reserve_frame(int lane, int length, int traffic_class = 0);
        extra_pins.pool_requests.reserve[lane] = 1;
        extra_pins.pool_requests.cells[lane] = 11'((length + 63)/64);
        extra_pins.pool_requests.qid[lane] = 4'(lane * 4 + traffic_class);
        descriptor_lengths[lane] = length;
    endtask

    task automatic allocate_frame(desc_id_t desc, int length, int key, output cell_id_t first);
        cell_id_t tail, address;
        allocate(desc, 0, key, '0, first);
        tail = first;
        for (int position = 1; position < (length+63)/64; position++) begin
            allocate(desc, position, key, tail, address);
            tail = address;
        end
    endtask

    task automatic publish_frame(desc_id_t desc, cell_id_t first, int lane,
                                 int traffic_class, int length, int key, logic [15:0] tag = 16'h5a40);
        extra_pins.publication = '{1, desc, first, 5'((length+63)/64),
            '{2'((lane+1)%ports), 2'(lane), 2'(traffic_class), 16'(length),
              tag, 2'(key), 1'(key >> 2)}};
        step();
    endtask

    task automatic pooled_prefetch();
        desc_id_t active_desc, successor_desc, scratch_desc;
        cell_id_t active_first, successor_first, scratch_first, scratch_tail, active_tail, address;
        int length;
        // Small needs all three active cells to stay live until the successor
        // can bind at 16 remaining beats.
        length = ports == 2 ? 129 : max_length;
        pins.ready = '0;
        reserve_frame(0, length, 1);
        reserve_frame(1, 128, 3);
        step();
        active_desc = bus.sampled_pool.grant_desc[0];
        scratch_desc = bus.sampled_pool.grant_desc[1];
        allocate(active_desc, 0, 17, '0, active_first);
        // Interleave the scratch chain with the frame to fragment both chains.
        allocate(scratch_desc, 0, 19, '0, scratch_first);
        allocate(active_desc, 1, 17, active_first, active_tail);
        allocate(scratch_desc, 1, 19, scratch_first, scratch_tail);
        for (int position = 2; position < (length+63)/64; position++) begin
            allocate(active_desc, position, 17, active_tail, address);
            active_tail = address;
        end
        publish_frame(active_desc, active_first, 0, 1, length, 5);
        repeat (4) begin
            pins.abort_lookup = '{1, scratch_first, '0};
            step();
        end
        pins.cleanup = '{1, 0, scratch_first, scratch_desc, 4'd7};
        step();
        pins.cleanup = '{1, 1, scratch_tail, scratch_desc, 4'd7};
        extra_pins.pool_requests.cleanup_release = 11'd2;
        step();

        reserve_frame(0, 129, 2);
        step();
        successor_desc = bus.sampled_pool.grant_desc[0];
        allocate_frame(successor_desc, 129, 91, successor_first);
        publish_frame(successor_desc, successor_first, 0, 2, 129, 6);
        until_remaining(0, 16);
        pins.ready = '0;
        repeat (latency+9) step();
        drain_owners();
    endtask

    task automatic pooled_cancel_and_reuse();
        desc_id_t desc;
        cell_id_t first;
        pins.ready = '0;
        reserve_frame(0, 65, 3);
        step();
        desc = bus.sampled_pool.grant_desc[0];
        allocate_frame(desc, 65, 22, first);
        publish_frame(desc, first, 0, 3, 65, 7);
        do step(); while (!bus.sampled.memory.issue.present);
        restart();
        reserve_frame(0, max_length, 3);
        step();
        desc = bus.sampled_pool.grant_desc[0];
        allocate_frame(desc, max_length, 133, first);
        publish_frame(desc, first, 0, 3, max_length, 0);
        drain_owners();
    endtask

    task automatic pooled_metadata();
        desc_id_t desc;
        cell_id_t first;
        int length, key;
        for (int lane = 0; lane < ports; lane++) begin
            for (int traffic_class = 1; traffic_class < 4; traffic_class++) begin
                pins.ready = '0;
                length = 60 + 3*traffic_class;
                key = 4*lane + traffic_class;
                reserve_frame(lane, length, traffic_class);
                step();
                desc = bus.sampled_pool.grant_desc[lane];
                allocate_frame(desc, length, key, first);
                publish_frame(desc, first, lane, traffic_class, length, key);
                drain_owners();
            end
        end
    endtask

    task automatic pooled_native_targets();
        desc_id_t desc;
        cell_id_t first;
        int allocated, frame_cells, frames, length, key;
        restart(1);
        for (int lane = 0; lane < ports; lane++) begin
            pins.ready = '0;
            reserve_frame(lane, 65, 1);
            step();
            desc = bus.sampled_pool.grant_desc[lane];
            allocate_frame(desc, 65, 0, first);
            publish_frame(desc, first, lane, 1, 65, 0, 16'h0000);
            reserve_frame(lane, 129, 2);
            step();
            desc = bus.sampled_pool.grant_desc[lane];
            allocate_frame(desc, 129, 255, first);
            publish_frame(desc, first, lane, 2, 129, 7, 16'hffff);
            repeat (latency+6) step();
            drain_owners();
        end

        // Queue complete frames on a stalled egress. Early short frames drive
        // descriptor rank; the remaining capacity drives cell address bits.
        pins.ready = '0;
        allocated = 0;
        frames = 0;
        while (allocated < capacity) begin
            frame_cells = frames < (ports == 4 ? 129 : 4) ? 1 : (max_length+63)/64;
            if (frame_cells > capacity-allocated) frame_cells = capacity-allocated;
            length = frame_cells * 64;
            key = (frames % 2 == 0) ? 0 : 255;
            reserve_frame(0, length, 3);
            step();
            desc = bus.sampled_pool.grant_desc[0];
            allocate_frame(desc, length, key, first);
            publish_frame(desc, first, 0, 3, length, key, 16'(frames));
            allocated += frame_cells;
            frames++;
        end
        if (bus.sampled_pool.after_edge.cells != 0)
            `uvm_fatal("POOL_NATIVE_FULL", "Native turnover sequence did not occupy all cells")
        $display("TX_NATIVE_POOL cells=%0d frames=%0d", allocated, frames);
        drain_owners();
    endtask

    task automatic early_reuse();
        desc_id_t old_desc, new_desc;
        cell_id_t first, tail, next_first;
        int peer;
        peer = ports-1;
        pins.ready = '0;
        reserve_frame(0, 65);
        step();
        old_desc = bus.sampled_pool.grant_desc[0];
        allocate(old_desc, 0, 15, '0, first);
        allocate(old_desc, 1, 16, first, tail);
        extra_pins.publication = '{1, old_desc, first, 5'd2,
            '{0, 0, 0, 16'd65, 16'd15, 2'd1, 1'b0}};
        step();
        reserve_frame(peer, 64);
        step();
        new_desc = bus.sampled_pool.grant_desc[peer];
        until_remaining(0, 1);
        pins.ready = '0;
        allocate(new_desc, 0, 143, '0, next_first);
        extra_pins.publication = '{1, new_desc, next_first, 5'd1,
            '{2'(peer), 2'(peer), 0, 16'd64, 16'd16, 2'd2, 1'b0}};
        step();
        step();
        drain_owners();
    endtask

    task automatic allocate(desc_id_t desc, int position, int key,
                             cell_id_t predecessor, output cell_id_t address);
        pins.write_cell = '{1, '0, payload(key, position), desc, 5'(position),
                            position != 0, predecessor};
        step();
        if (!bus.sampled_pool.write_accept) `uvm_fatal("POOL_STIMULUS", "Write did not allocate")
        address = bus.sampled_pool.write_id;
    endtask

    task automatic pooled_round(logic [MAX_PORTS-1:0] mask, int key, bit varied);
        desc_id_t cleanup_id;
        cell_id_t cleanup_address, address, first;
        int length, final_beats;
        pins.ready = '0;
        // Launch admitted frames on their matching physical RX lanes.
        for (int lane = 0; lane < ports; lane++) begin
            if (!mask[lane]) continue;
            length = varied ? 60 + $urandom_range(85) : 64;
            reserve_frame(lane, length);
        end
        step();
        ids = bus.sampled_pool.grant_desc;

        // Reserve scratch concurrently with the first materialization.
        extra_pins.pool_requests.reserve[0] = 1;
        extra_pins.pool_requests.cells[0] = 11'd2;
        for (int lane = 0; lane < ports; lane++) begin
            if (!mask[lane]) continue;
            length = descriptor_lengths[lane];
            allocate(ids[lane], 0, key + lane, '0, first);
            if (bus.sampled_pool.request.reserve[0])
                cleanup_id = bus.sampled_pool.grant_desc[0];
            tails[lane] = first;
            for (int position = 1; position < (length+63)/64; position++) begin
                allocate(ids[lane], position, key + lane, tails[lane], address);
                tails[lane] = address;
            end
            extra_pins.publication = '{1, ids[lane], first, 5'((length+63)/64),
                '{2'(lane), 2'(lane), 0, 16'(length), 16'(key), 2'd1, 1'b0}};
            step();
        end
        allocate(cleanup_id, 0, key+9, '0, cleanup_address);

        // Hold frame finals at all participating sinks before the merge edge.
        for (int lane = 0; lane < ports; lane++) begin
            if (!mask[lane]) continue;
            until_remaining(lane, 1);
            pins.ready[lane] = 0;
            if (varied) repeat ($urandom_range(3)) step();
        end
        step();
        pins.ready = mask;
        pins.cleanup = '{1, 1, cleanup_address, cleanup_id, 4'd0};
        extra_pins.pool_requests.cleanup_release = 11'd2;
        step();
        final_beats = 0;
        for (int lane = 0; lane < ports; lane++)
            final_beats += int'(bus.sampled.stream.accept[lane].frame_final);
        if (final_beats != $countones(mask))
            `uvm_fatal("POOL_STIMULUS", "Final-beat merge witness did not reach all selected lanes")
        drain_owners();
    endtask

    virtual task exercise();
        logic [MAX_PORTS-1:0] full_mask, sparse_mask;
        full_mask = 4'((1 << ports)-1);
        sparse_mask = (ports == 4) ? 4'b1001 : 4'b0010;
        pooled_round(full_mask, 17, 0);
        pooled_round(sparse_mask, 31, 0);
        early_reuse();
        repeat (24) begin
            logic [MAX_PORTS-1:0] mask;
            mask = 4'($urandom_range(1, int'(full_mask)));
            pooled_round(mask, int'($urandom()), 1);
        end
        pooled_prefetch();
        pooled_cancel_and_reuse();
        pooled_metadata();
        if ($test$plusargs("TX_NATIVE_TARGETS")) pooled_native_targets();
    endtask
endclass
