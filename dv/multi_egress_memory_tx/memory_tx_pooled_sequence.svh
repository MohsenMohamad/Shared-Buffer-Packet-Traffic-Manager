class memory_tx_pooled_sequence extends memory_tx_sequence;
    typedef cell_id_t [23:0] cleanup_chain_t;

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
                                 int traffic_class, int length, int key, logic [15:0] tag = 16'h5a40,
                                 int ingress = -1);
        if (ingress < 0) ingress = (lane+1)%ports;
        extra_pins.publication = '{1, desc, first, 5'((length+63)/64),
            '{2'(ingress), 2'(lane), 2'(traffic_class), 16'(length),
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

    task automatic reserve_native(int ingress, int qid, int cells, output desc_id_t desc);
        extra_pins.pool_requests.reserve[ingress] = 1;
        extra_pins.pool_requests.cells[ingress] = 11'(cells);
        extra_pins.pool_requests.qid[ingress] = 4'(qid);
        step();
        desc = bus.sampled_pool.grant_desc[ingress];
    endtask

    task automatic send_native(int ingress, int lane, int traffic_class, int length,
                               int key, output desc_id_t desc);
        cell_id_t first;
        reserve_native(ingress, 4*lane+traffic_class, (length+63)/64, desc);
        allocate_frame(desc, length, key, first);
        publish_frame(desc, first, lane, traffic_class, length, key, 16'(key), ingress);
    endtask

    task automatic abort_native(desc_id_t desc, int qid, cleanup_chain_t chain, int written,
                                int reservation);
        for (int position = 0; position < written; position++) begin
            bit final_cell;
            final_cell = position == written-1;
            if (!final_cell) pins.abort_lookup = '{1, chain[position], '0};
            pins.cleanup = '{1, final_cell, chain[position], desc, 4'(qid)};
            if (final_cell) extra_pins.pool_requests.cleanup_release = 11'(reservation);
            step();
        end
    endtask

    task automatic pooled_native_ranges();
        desc_id_t descriptors[256];
        int lengths[256];
        int descriptor_capacity, max_cells;
        cell_id_t first;
        cleanup_chain_t scratch;
        descriptor_capacity = ports == 4 ? 256 : 8;
        max_cells = (max_length+63)/64;
        for (int ingress = 0; ingress < ports; ingress++) begin
            for (int count = 1; count <= max_cells; count++) begin
                desc_id_t desc;
                reserve_native(ingress, 4*ingress, count, desc);
                allocate(desc, 0, count, '0, scratch[0]);
                abort_native(desc, 4*ingress, scratch, 1, count);
            end
        end
        for (int qid = 0; qid < 4*ports; qid++) begin
            int unreserved, count;
            pins.ready = '0;
            unreserved = capacity;
            // Reserve all credits before the first write to separate the
            // physical-free transition from the unreserved transition.
            for (int frame = 0; frame < descriptor_capacity; frame++) begin
                count = unreserved - (descriptor_capacity-frame-1);
                if (count > max_cells) count = max_cells;
                reserve_native((qid+frame)%ports, qid, count, descriptors[frame]);
                lengths[frame] = 64*count;
                unreserved -= count;
            end
            // The driver mailbox gets the pre-edge observation. The next
            // idle sample sees the settled credit counts checked by UVM.
            step();
            if (bus.sampled_pool.before_edge.reserved != 11'(capacity) ||
                bus.sampled_pool.before_edge.descriptors != 0)
                `uvm_fatal("NATIVE_RESERVATION_PEAK", "Both pools must reach their reservation limits")
            for (int frame = 0; frame < descriptor_capacity; frame++) begin
                allocate_frame(descriptors[frame], lengths[frame], frame+qid, first);
                if (frame == descriptor_capacity-1)
                    scratch[0] = first;
                else
                    publish_frame(descriptors[frame], first, qid/4, qid%4, lengths[frame],
                                  frame+qid, 16'(frame), (qid+frame)%ports);
            end
            step();
            if (bus.sampled_pool.before_edge.cells != 0 ||
                bus.sampled_pool.before_edge.held[qid] != 11'(capacity))
                `uvm_fatal("NATIVE_QUEUE_PEAK", "Queue must own every materialized cell")
            // Abort the highest ranked descriptor while the first published
            // frame retires. Its one-cell reservation is kept outside TX.
            until_remaining(qid/4, 1);
            abort_native(descriptors[descriptor_capacity-1], qid, scratch, 1, 1);
            if (!bus.sampled.stream.accept[qid/4].frame_final)
                `uvm_fatal("NATIVE_HIGH_RANK_ABORT", "High-rank abort must overlap a TX final")
            drain_owners();
        end
        $display("TX_NATIVE_WITNESS all_queue_credit_peaks_and_descriptor_exhaustion");
    endtask

    task automatic require_native_successor(int lane, desc_id_t first, desc_id_t second);
        until_remaining(lane, 16);
        pins.ready[lane] = 0;
        repeat (ports+latency+2) step();
        if (!bus.stream.active_after[lane].present || bus.stream.active_after[lane].desc != first ||
            !bus.stream.next_after[lane].present || bus.stream.next_after[lane].desc != second)
            `uvm_fatal("NATIVE_SUCCESSOR", "Both ordered owners must be live")
    endtask

    task automatic pooled_native_lengths();
        desc_id_t active_desc, next_desc;
        for (int lane = 0; lane < ports; lane++) begin
            for (int length = 60; length <= max_length; length++) begin
                if (length >= 74 && length < max_length-1 && (length+1)%64 >= 3) continue;
                pins.ready = '0;
                send_native(length%ports, lane, (length+1)%4, 129, 0, active_desc);
                send_native((length+1)%ports, lane, length%4, length, 255, next_desc);
                require_native_successor(lane, active_desc, next_desc);
                drain_owners();
            end
        end
        $display("TX_NATIVE_WITNESS successor_boundary_lengths_all_lanes");
    endtask

    task automatic pooled_native_address_overlap(int lane, int blocked);
        desc_id_t active_desc, next_desc, scratch_desc, blocker;
        cell_id_t active_first, next_first, next_last;
        cleanup_chain_t scratch;
        int peer, cells_per_frame, count, scratch_credit;
        peer = (lane+1)%ports;
        cells_per_frame = (max_length+63)/64;
        pins.ready = '0;
        for (int left = blocked; left > 0; left -= count) begin
            count = left > cells_per_frame ? cells_per_frame : left;
            send_native(peer, peer, 0, count*64, left, blocker);
        end
        reserve_native(lane, 4*lane+1, 3, active_desc);
        allocate_frame(active_desc, 129, 0, active_first);
        publish_frame(active_desc, active_first, lane, 1, 129, 0, 16'h0000, lane);
        reserve_native(peer, 4*lane+2, 2, next_desc);
        scratch_credit = blocked == 0 ? cells_per_frame : 2;
        reserve_native(lane, 4*peer+lane%4, scratch_credit, scratch_desc);
        allocate(scratch_desc, 0, 73, '0, scratch[0]);
        allocate(next_desc, 0, 255, '0, next_first);
        allocate(scratch_desc, 1, 73, scratch[0], scratch[1]);
        allocate(next_desc, 1, 255, next_first, next_last);
        publish_frame(next_desc, next_first, lane, 2, 65, 255, 16'hffff, peer);
        if (blocked != 0 && (int'(active_first) < blocked || int'(next_first) < blocked))
            `uvm_fatal("NATIVE_HIGH_ADDRESS", "Live low-address blockers must persist through publication")
        require_native_successor(lane, active_desc, next_desc);
        // With ten beats left, the next accepted beat retires the first cell.
        until_remaining(lane, 10);
        for (int position = 0; position < 2; position++) begin
            if (position == 0) pins.abort_lookup = '{1, scratch[0], '0};
            pins.cleanup = '{1, position == 1, scratch[position], scratch_desc, 4'(4*peer+lane%4)};
            if (position == 1) extra_pins.pool_requests.cleanup_release = 11'(scratch_credit);
            step();
            if (position == 0 && !bus.sampled.stream.returns[lane].cell_return)
                `uvm_fatal("NATIVE_POOL_CLEANUP", "Fragmented cleanup must coincide with TX cell retirement")
        end
        drain_owners();
    endtask

    task automatic pooled_native_link(int predecessor, int successor);
        desc_id_t blockers[7], link_desc;
        cleanup_chain_t addresses[7];
        int owner_at[16], sizes[7], used[7];
        int high, filler, owner;
        cell_id_t first, last;
        high = predecessor > successor ? predecessor : successor;
        pins.ready = '0;
        foreach (sizes[i]) begin
            sizes[i] = 0;
            used[i] = 0;
            addresses[i] = '0;
        end
        filler = 0;
        for (int address = 0; address <= high; address++) begin
            if (address == predecessor) owner = 0;
            else if (address == successor) owner = 1;
            else begin
                owner = 2 + filler/3;
                filler++;
            end
            owner_at[address] = owner;
            sizes[owner]++;
        end
        foreach (sizes[i])
            if (sizes[i] != 0) reserve_native(i%ports, 0, sizes[i], blockers[i]);
        for (int address = 0; address <= high; address++) begin
            owner = owner_at[address];
            allocate(blockers[owner], used[owner], owner, used[owner] == 0 ? '0 :
                     addresses[owner][used[owner]-1], addresses[owner][used[owner]]);
            used[owner]++;
        end
        abort_native(blockers[0], 0, addresses[0], 1, 1);
        // An ascending chain can release both blockers first. A descending
        // chain keeps the lower address occupied until after the predecessor.
        if (predecessor < successor) abort_native(blockers[1], 0, addresses[1], 1, 1);
        reserve_native(1, 5, 2, link_desc);
        allocate(link_desc, 0, predecessor, '0, first);
        if (predecessor > successor) abort_native(blockers[1], 0, addresses[1], 1, 1);
        allocate(link_desc, 1, successor+128, first, last);
        if (int'(first) != predecessor || int'(last) != successor)
            `uvm_fatal("NATIVE_LINK_WITNESS", "Allocator did not supply the intended predecessor and successor")
        publish_frame(link_desc, first, 1, 1, 65, successor, 16'(predecessor), 1);
        until_remaining(1, 1);
        for (int group = 2; group < 7; group++)
            if (sizes[group] != 0) abort_native(blockers[group], 0, addresses[group], sizes[group], sizes[group]);
        drain_owners();
    endtask

    task automatic pooled_native_ordering();
        pooled_native_lengths();
        for (int lane = 0; lane < ports; lane++) begin
            pooled_native_address_overlap(lane, 0);
            pooled_native_address_overlap(lane, capacity-7);
        end
        $display("TX_NATIVE_WITNESS high_address_promotion_and_fragmented_cleanup");
        // Only the small elaboration instruments the complete link array.
        if (ports == 2) begin
            // The final physical address cannot have a successor. Reaching
            // it already needs every lower address live and consumes the last credit.
            for (int predecessor = 0; predecessor < capacity-1; predecessor++)
                for (int successor = 0; successor <= capacity; successor++) begin
                    int address;
                    address = successor % capacity;
                    if (address != predecessor) pooled_native_link(predecessor, address);
                end
            $display("TX_NATIVE_WITNESS complementary_link_rewrites");
        end
    endtask

    task automatic pooled_reset_live_successor();
        desc_id_t active_desc, old_desc, new_desc;
        cell_id_t old_first, new_first;
        for (int lane = 1; lane < ports; lane++) begin
            restart();
            send_native(lane, lane, 1, 129, 0, active_desc);
            send_native(lane, lane, 2, 65, 17, old_desc);
            until_remaining(lane, 16);
            pins.ready = '0;
            do step(); while (!(bus.sampled.memory.issue.present &&
                                int'(bus.sampled.memory.issue.egress_id) == lane &&
                                bus.sampled.memory.issue.desc == old_desc));
            if (!bus.sampled.caller.active_owner[lane].present ||
                bus.sampled.caller.active_owner[lane].desc != active_desc ||
                !bus.sampled.caller.next_owner[lane].present ||
                bus.sampled.caller.next_owner[lane].desc != old_desc ||
                bus.sampled.memory.issue.position != 0)
                `uvm_fatal("LIVE_SUCCESSOR_RESET", "Expected first read of the bound successor before reset")
            old_first = bus.sampled.memory.issue.address;
            // Cancel before the next response edge, including the L=1 case.
            restart();
            send_native(lane, lane, 1, 129, 206, active_desc);
            reserve_native(lane, 4*lane+2, 2, new_desc);
            allocate_frame(new_desc, 65, 238, new_first);
            if (new_desc != old_desc || new_first != old_first)
                `uvm_fatal("LIVE_SUCCESSOR_REUSE", "Real allocator must reuse the cancelled descriptor and first cell")
            publish_frame(new_desc, new_first, lane, 2, 65, 238, 16'd17, lane);
            drain_owners();
            $display("TX_NATIVE_WITNESS reset_live_successor lane=%0d descriptor=%0d first_cell=%0d latency=%0d",
                     lane, new_desc, new_first, latency);
        end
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
        string native_witness;
        full_mask = 4'((1 << ports)-1);
        sparse_mask = (ports == 4) ? 4'b1001 : 4'b0010;
        pooled_round(full_mask, 17, 0);
        pooled_round(sparse_mask, 31, 0);
        early_reuse();
        if (!$value$plusargs("TX_NATIVE_CLOSURE=%s", native_witness)) begin
            repeat (24) begin
                logic [MAX_PORTS-1:0] mask;
                mask = 4'($urandom_range(1, int'(full_mask)));
                pooled_round(mask, int'($urandom()), 1);
            end
        end
        pooled_prefetch();
        pooled_cancel_and_reuse();
        pooled_metadata();
        if ($test$plusargs("TX_NATIVE_TARGETS")) pooled_native_targets();
        case (native_witness)
            "range": pooled_native_ranges();
            "ordering": pooled_native_ordering();
            "reset-successor": pooled_reset_live_successor();
            "": ;
            default: `uvm_fatal("NATIVE_WITNESS", "Unknown pooled native closure sequence")
        endcase
    endtask
endclass
