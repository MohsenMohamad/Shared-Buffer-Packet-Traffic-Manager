    `define TM20_RX `TM20_DATAPATH.rx
    `define TM20_SYSTEM `TM20_DATAPATH.pooled.system
`ifdef TM20_COMPONENT
    `ifdef TM20_REAL_POOLS
        `define TM20_POOLS `TM20_DATAPATH.pools
    `else
        `define TM20_POOLS `TM20_DATAPATH
    `endif
`else
    `define TM20_POOLS `TM20_DATAPATH.pooled.pools
`endif

    typedef struct packed {
        logic [1:0] capture_count;
        logic [2:0] stage_count, status_head, status_tail;
        logic [3:0] status_count;
        bit assembling, draining, pending;
        logic [2:0] completed_cells, receiving_suffix;
        bit pop, first, discard, assembly_write, assembly_close, abort_mark;
        bit status_insert, status_pop, owner_insert, take_write;
        logic [7:0] completion;
        logic [2:0] staged_slot, owner_slot;
        ingress_t popped;
        write_grant_t staged;
    } lane_view_t;

    lane_view_t [N_RX-1:0] lane_view, edge_lane;
    reservation_t [N_RX-1:0] owner_destination;
    abort_t [N_RX-1:0] abort_destination;
    longint unsigned edge_number;
`ifndef TM20_COMPONENT
    slot_mask_t slot_reserve, slot_capture_enable, slot_retire;
    slot_state_view_t slot_states;
    logic [PORTS-1:0][DATA_SLOTS-1:0][511:0] slot_data;
    logic [N_Q-1:0] queue_append_enable, queue_pop_enable;
    desc_count_t [N_Q-1:0] queue_depth;
    typedef logic [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] binding_mask_t;
    typedef queue_binding_t [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] bindings_t;
    binding_mask_t frame_slot_write, frame_slot_clear;
    bindings_t frame_slot_bus, frame_slot_state;

    for (genvar q = 0; q < N_Q; q++) begin : g_queue_probe
        assign queue_append_enable[q] = `TM20_SYSTEM.scheduler.queues.g_queue[q].append;
        assign queue_pop_enable[q] = `TM20_SYSTEM.scheduler.queues.g_queue[q].remove;
        assign queue_depth[q] = `TM20_SYSTEM.scheduler.queues.queue_state[q].depth;
    end
    for (genvar p = 0; p < N_TX; p++) begin : g_binding_probe
        for (genvar s = 0; s < tm_scheduler_pkg::FRAME_SLOTS; s++) begin : g_frame_slot
            assign frame_slot_write[p][s] = `TM20_SYSTEM.scheduler.slot_control[p][s].write;
            assign frame_slot_clear[p][s] = `TM20_SYSTEM.scheduler.slot_control[p][s].clear;
            assign frame_slot_bus[p][s] = `TM20_SYSTEM.scheduler.slot_capture[p][s];
            assign frame_slot_state[p][s] = `TM20_SYSTEM.scheduler.slots[p][s];
        end
    end

    for (genvar p = 0; p < PORTS; p++) begin : g_tx_probe
        for (genvar s = 0; s < DATA_SLOTS; s++) begin : g_slot_probe
            if (p < N_TX) begin : g_present
                `define TM20_TX_SLOT `TM20_SYSTEM.controller.g_tx[p].slots
                assign slot_reserve[p][s] = `TM20_TX_SLOT.g_slot[s].reserve_here;
                assign slot_capture_enable[p][s] = `TM20_TX_SLOT.g_slot[s].capture_here;
                assign slot_retire[p][s] = `TM20_TX_SLOT.g_slot[s].retire_here;
                assign slot_states[p][s] = `TM20_TX_SLOT.state[s];
                assign slot_data[p][s] = `TM20_TX_SLOT.payload[s];
                `undef TM20_TX_SLOT
            end else begin : g_absent
                assign slot_reserve[p][s] = 0;
                assign slot_capture_enable[p][s] = 0;
                assign slot_retire[p][s] = 0;
                assign slot_states[p][s] = '0;
                assign slot_data[p][s] = '0;
            end
        end
    end

    function automatic transport_edge_t sample_transport();
        transport_edge_t value;
        value = '0;
        value.old_slots = slot_states;
        value.reserved = slot_reserve;
        value.captured = slot_capture_enable;
        value.retired = slot_retire;
        value.read_enable = `TM20_DATAPATH.ram_read.enable;
        if (value.read_enable)
            value.read_address = 32'(`TM20_DATAPATH.ram_read.address);
        if (`TM20_SYSTEM.issue.enable)
            value.issue = '{1, 32'(`TM20_SYSTEM.issue.egress), 32'(`TM20_SYSTEM.issue.slot),
                32'(`TM20_SYSTEM.issue.cell_ref.desc), 32'(`TM20_SYSTEM.issue.cell_ref.position),
                32'(`TM20_SYSTEM.issue.cell_ref.address)};
        if (`TM20_SYSTEM.capture.enable)
            value.capture = '{1, 32'(`TM20_SYSTEM.capture.egress), 32'(`TM20_SYSTEM.capture.slot),
                `TM20_SYSTEM.capture.data};
        if (`TM20_SYSTEM.links.tx_lookup.enable)
            value.link = '{1, 32'(`TM20_SYSTEM.links.tx_lookup.address), 32'(`TM20_SYSTEM.links.tx_next)};
        for (int p = 0; p < N_TX; p++) begin
            value.accepted[p] = `TM20_SYSTEM.accept[p].beat;
            value.accepted_final[p] = `TM20_SYSTEM.accept[p].frame_final;
        end
        return value;
    endfunction

`endif

    for (genvar p = 0; p < N_RX; p++) begin : g_probe
        `define TM20_LANE `TM20_RX.g_ingress[p].lane
        assign lane_view[p].capture_count = 2'(`TM20_LANE.capture_count_q);
        assign lane_view[p].stage_count = 3'(`TM20_LANE.stage_used);
        assign lane_view[p].completed_cells = 3'(`TM20_LANE.closed_q);
        assign lane_view[p].receiving_suffix = 3'(`TM20_LANE.receiving_closed_q);
        assign lane_view[p].status_head = `TM20_LANE.status_head_q;
        assign lane_view[p].status_tail = `TM20_LANE.status_tail_q;
        assign lane_view[p].status_count = 4'(`TM20_LANE.status_count_q);
        assign lane_view[p].assembling = !`TM20_LANE.service_first_q && !`TM20_LANE.drain_q;
        assign lane_view[p].draining = `TM20_LANE.drain_q;
        assign lane_view[p].pending = `TM20_LANE.cleanup_q.pending;
        assign lane_view[p].pop = `TM20_LANE.service_pop;
        assign lane_view[p].first = `TM20_LANE.status_insert;
        assign lane_view[p].discard = `TM20_LANE.service_discard;
        assign lane_view[p].popped = '{`TM20_LANE.service_pop, `TM20_LANE.head.beat,
                                      `TM20_LANE.head.metadata};
        assign lane_view[p].assembly_write = `TM20_LANE.assembly_write;
        assign lane_view[p].assembly_close = `TM20_LANE.assembly_close;
        assign lane_view[p].abort_mark = `TM20_LANE.abort_mark;
        assign lane_view[p].status_insert = `TM20_LANE.status_insert;
        assign lane_view[p].status_pop = `TM20_LANE.status_pop;
        assign lane_view[p].owner_insert = `TM20_LANE.owner_insert;
        assign lane_view[p].owner_slot = `TM20_LANE.status_tail_q;
        assign lane_view[p].take_write = `TM20_LANE.write_take;
        assign lane_view[p].staged_slot = `TM20_LANE.staged_head.slot;
        assign lane_view[p].staged = '{
            present: `TM20_LANE.staged_ready, ingress_port: p,
            descriptor: 32'(`TM20_LANE.owner[lane_view[p].staged_slot].desc),
            position: 32'(`TM20_LANE.staged_head.position),
            final_cell: `TM20_LANE.staged_head.final_cell, canceled: 0
        };
        for (genvar s = 0; s < STATUS_DEPTH; s++) begin : g_status_probe
            assign lane_view[p].completion[s] =
                !`TM20_LANE.g_status_slot[s].insert &&
                (`TM20_LANE.g_status_slot[s].publish || `TM20_LANE.g_status_slot[s].abort_done);
        end
        assign owner_destination[p] = '{
            present: edge_lane[p].owner_insert,
            qid: 32'(`TM20_LANE.owner[edge_lane[p].owner_slot].qid),
            cells: 32'(`TM20_LANE.owner[edge_lane[p].owner_slot].cells),
            descriptor: 32'(`TM20_LANE.owner[edge_lane[p].owner_slot].desc)
        };
        assign abort_destination[p] = '{
            present: `TM20_LANE.cleanup_q.pending,
            descriptor: 32'(`TM20_LANE.cleanup_q.owner.desc),
            qid: 32'(`TM20_LANE.cleanup_q.owner.qid),
            reserved_cells: 32'(`TM20_LANE.cleanup_q.owner.cells),
            assigned_cells: 32'(`TM20_LANE.cleanup_q.remaining),
            chain_head: 32'(`TM20_LANE.cleanup_q.head)
        };
        `undef TM20_LANE
    end

    function automatic state_t sample_state();
        state_t value;
        value = '0;
        value.initialized = initialized;
        value.running = running;
        value.pool.physical_free = 32'(free_cells);
        value.pool.unreserved = 32'(unreserved);
        value.pool.reserved_free = 32'(reserved_free);
        value.pool.free_desc = 32'(free_desc);
        for (int q = 0; q < N_Q; q++)
            value.pool.held[q] = 11'(held[q]);
        value.admit_cursor = 32'(`TM20_RX.admission.cursor_q);
        value.write_cursor = 32'(`TM20_RX.write_cursor_q);
        value.cleanup_cursor = 32'(`TM20_RX.cleanup_cursor_q);
        value.publication_pending = `TM20_RX.publication_valid_q;
        for (int p = 0; p < N_RX; p++) begin
            value.capture_depth[p] = lane_view[p].capture_count;
            value.stage_depth[p] = lane_view[p].stage_count;
            value.status_depth[p] = lane_view[p].status_count;
            value.status_head[p] = lane_view[p].status_head;
            value.status_tail[p] = lane_view[p].status_tail;
            value.assembling[p] = lane_view[p].assembling;
            value.draining[p] = lane_view[p].draining;
            value.cleanup_pending[p] = lane_view[p].pending;
        end
        return value;
    endfunction

    function automatic publication_t publication_view(queue_publication_t record);
        if (!record.present)
            return '0;
        return '{1, 32'(record.metadata.source), 32'(record.desc), 32'(record.qid),
                 32'(record.metadata.first_cell), 32'(record.metadata.cells),
                 record.metadata.length, record.metadata.tag_value,
                 record.metadata.original_ecn, record.metadata.mark_request};
    endfunction

    function automatic return_t cleanup_view(
        bit present, bit has_cell, bit done, cell_id_t address,
        desc_id_t descriptor, qid_t qid, cell_count_t released
    );
        return '{present, has_cell, done, 32'(address), 32'(descriptor), 32'(qid), 32'(released)};
    endfunction

    function automatic decision_t decision_at(int rank);
        if (decision[rank].present)
            return '{1, 32'(decision[rank].ingress), decision[rank].metadata,
                decision[rank].route_valid, 32'(decision[rank].qid), 32'(decision[rank].requested),
                decision[rank].result, decision[rank].reason};
        return '0;
    endfunction

    function automatic reservation_t reservation_at(int rank);
        if (`TM20_POOLS.reserve_commit[rank])
            return '{1, 32'(`TM20_POOLS.reserve_qid[rank]),
                32'(`TM20_POOLS.reserve_cells[rank]), 32'(`TM20_POOLS.grant_desc[rank])};
        return '0;
    endfunction

    function automatic edge_t sample_ingress();
        edge_t value;
        value = '0;
        value.pre_edge = edge_number;
        value.rst_n = rst_n;
        value.reset_assertion = stream.reset_assertion;
        value.run_enable = stream.run_enable;
        value.policy = stream.policy;
        value.old = sample_state();
        value.offered[N_RX-1:0] = ingress;
        value.ready[N_RX-1:0] = ingress_ready;
        value.capture[N_RX-1:0] = capture_push;
        value.pulse[N_RX-1:0] = disposition;
        value.rank_valid[N_RX-1:0] = `TM20_DATAPATH.rank_valid;
        for (int p = 0; p < N_RX; p++) begin
            value.pop[p] = lane_view[p].pop;
            value.first[p] = lane_view[p].first;
            value.discard[p] = lane_view[p].discard;
            if (lane_view[p].pop)
                value.popped[p] = lane_view[p].popped;
            value.assembly_write[p] = lane_view[p].assembly_write;
            value.assembly_close[p] = lane_view[p].assembly_close;
            value.invalidate[p] = lane_view[p].abort_mark;
            value.status_insert[p] = lane_view[p].status_insert;
            value.status_pop[p] = lane_view[p].status_pop;
            value.status_ready_write[p] = lane_view[p].completion;
            value.decision[p] = decision_at(p);
            value.reserve[p] = reservation_at(p);
            if (value.rank_valid[p])
                value.rank_id[p] = 8'(`TM20_DATAPATH.rank_id[p]);
            value.staged_remove |= lane_view[p].take_write;
        end
        for (int p = 0; p < N_TX; p++) begin
            if (`TM20_POOLS.tx_present[p])
                value.pool_return[p] = '{1, 1, `TM20_POOLS.tx_final[p],
                    32'(`TM20_POOLS.tx_cell[p]), 32'(`TM20_POOLS.tx_desc[p]),
                    32'(`TM20_POOLS.tx_qid[p]), 0};
            else
                value.pool_return[p].done = `TM20_POOLS.tx_final[p];
        end
        if (`TM20_RX.write_grant.present) begin
            value.write_grant = lane_view[`TM20_RX.write_grant.ingress].staged;
            value.write_grant.present = 1;
            value.write_grant.canceled = !`TM20_RX.write_offer;
        end
        value.write_offer = `TM20_POOLS.write_offer;
        value.write_accept = `TM20_POOLS.write_accept;
        if (value.write_accept)
            value.write_id = 32'(`TM20_POOLS.write_id);
        if (`TM20_DATAPATH.committed_write.enable)
            value.committed_write = '{1, 32'(`TM20_DATAPATH.committed_write.address),
                                      `TM20_DATAPATH.committed_write.data};
        if (`TM20_DATAPATH.ram_write.enable)
            value.ram_write = '{1, 32'(`TM20_DATAPATH.ram_write.address), `TM20_DATAPATH.ram_write.data};
        if (`TM20_DATAPATH.committed_append.enable)
            value.committed_append = '{1, 32'(`TM20_DATAPATH.committed_append.predecessor),
                                       32'(`TM20_DATAPATH.committed_append.successor)};
`ifdef TM20_COMPONENT
        if (`TM20_DATAPATH.committed_append.enable)
            value.link_append = '{1, 32'(`TM20_DATAPATH.committed_append.predecessor),
                                  32'(`TM20_DATAPATH.committed_append.successor)};
        value.queue_append = publication_view(`TM20_DATAPATH.accepted_publication);
        if (`TM20_DATAPATH.cleanup_lookup.enable)
            value.cleanup_lookup = '{1, 32'(`TM20_DATAPATH.cleanup_lookup.address),
                                     32'(`TM20_DATAPATH.cleanup_next)};
`else
        if (`TM20_SYSTEM.links.append.enable)
            value.link_append = '{1, 32'(`TM20_SYSTEM.links.append.predecessor),
                                  32'(`TM20_SYSTEM.links.append.successor)};
        value.queue_append = publication_view(`TM20_SYSTEM.scheduler.queues.published);
        if (`TM20_SYSTEM.links.abort_lookup.enable)
            value.cleanup_lookup = '{1, 32'(`TM20_SYSTEM.links.abort_lookup.address),
                                     32'(`TM20_SYSTEM.links.abort_next)};
`endif
        value.final_record = publication_view(`TM20_RX.final_record);
        value.publication = publication_view(publication);
        value.cleanup_grant = `TM20_RX.cleanup_grant.present;
        value.cleanup_ingress = 32'(`TM20_RX.cleanup_grant.ingress);
        value.cleanup = cleanup_view(`TM20_RX.cleanup_present, `TM20_RX.cleanup_has_cell,
            `TM20_RX.cleanup_done, `TM20_RX.cleanup_cell, `TM20_RX.cleanup_desc,
            `TM20_RX.cleanup_qid, `TM20_RX.cleanup_released);
        value.pool_return[N_TX] = cleanup_view(`TM20_POOLS.cleanup_present, `TM20_POOLS.cleanup_has_cell,
            `TM20_POOLS.cleanup_done, `TM20_POOLS.cleanup_cell, `TM20_POOLS.cleanup_desc,
            `TM20_POOLS.cleanup_qid, `TM20_POOLS.cleanup_released);
        return value;
    endfunction

`ifndef TM20_COMPONENT
    function automatic packet_edge_t sample_packets(edge_t pre);
        packet_edge_t value;
        queue_dispatch_t dispatch;
        value = '0;
        value.active = rst_n && initialized && running;
        value.ingress = pre.offered;
        value.ingress_ready = pre.ready;
        value.egress_ready = stream.retire_ready;
        value.policy = pre.policy;
        value.held = pre.old.pool.held;
        value.publication = pre.queue_append;
        for (int j = 0; j < N_RX; j++)
            if (pre.decision[j].present && pre.decision[j].ingress_port < N_RX)
                value.admission[pre.decision[j].ingress_port] =
                    '{1, pre.reserve[j].present, pre.reserve[j].descriptor};
        if (pre.cleanup.done)
            value.abort_completion[pre.cleanup_ingress] =
                '{1, pre.cleanup.qid, pre.cleanup.descriptor};
        if (queue_append_enable != (N_Q'(value.publication.present) << value.publication.qid))
            $fatal(1, "QUEUE_PHYSICAL_APPEND edge=%0d", edge_number);
        for (int p = 0; p < N_TX; p++) begin
            logic [N_CLASS-1:0] pops;
            dispatch = `TM20_SYSTEM.scheduler.queues.dispatched[p];
            pops = queue_pop_enable[p*N_CLASS +: N_CLASS];
            if (pops != (N_CLASS'(dispatch.present) << (int'(dispatch.qid) % N_CLASS)))
                $fatal(1, "QUEUE_PHYSICAL_POP edge=%0d lane=%0d", edge_number, p);
            if (dispatch.present)
                value.dispatch[p] = '{1, 32'(dispatch.qid), 32'(dispatch.desc)};
            for (int s = 0; s < tm_scheduler_pkg::FRAME_SLOTS; s++) begin
                if (`TM20_SYSTEM.slot_control[p][s].write) begin
                    assert (!value.binding[p].present)
                        else $fatal(1, "BIND_MULTIPLICITY edge=%0d lane=%0d", edge_number, p);
                    value.binding[p] = publication_view(`TM20_SYSTEM.scheduler.slot_capture[p][s]);
                    assert (value.binding[p].present)
                        else $fatal(1, "BIND_EMPTY_WRITE edge=%0d lane=%0d", edge_number, p);
                end
            end
            if (egress[p].valid)
                value.egress[p] = '{1, egress[p].beat, '{
                    32'(egress[p].source), 32'(egress[p].destination), 32'(egress[p].traffic_class),
                    egress[p].length, egress[p].tag_value, egress[p].original_ecn, egress[p].mark_request
                }, 32'(`TM20_SYSTEM.active_owner[p].desc)};
        end
        return value;
    endfunction

`endif

    // The clock driver samples resolved pins before the DUT edge, then
    // releases the completed record after the physical state has settled.
    always @(stream.request_id) begin
        edge_t pre;
        transport_edge_t tx_pre;
`ifndef TM20_COMPONENT
        binding_mask_t captured_bindings, cleared_bindings;
        bindings_t slot_capture_data, old_frame_slots;
        desc_count_t [N_Q-1:0] old_queue_depth;
        logic [N_Q-1:0] committed_append, committed_pop;
`endif
        if (stream.request_id != 0) begin
            rst_n = stream.rst_n;
            #1ns;
            pre = sample_ingress();
`ifndef TM20_COMPONENT
            tx_pre = sample_transport();
            schedule.queue_balance = '0;
            schedule.port_balance = '0;
            schedule.queue_balance[N_Q-1:0] = `TM20_SYSTEM.scheduler.queue_balance;
            schedule.port_balance[N_TX-1:0] = `TM20_SYSTEM.scheduler.port_balance;
`else
            tx_pre = '0;
            if ($onehot(`TM20_DATAPATH.tx_present & ~`TM20_DATAPATH.tx_final))
                for (int p = 0; p < N_TX; p++)
                    if (`TM20_DATAPATH.tx_lookup[p].enable)
                        tx_pre.link = '{1, 32'(`TM20_DATAPATH.tx_lookup[p].address),
                                        32'(`TM20_DATAPATH.tx_successor[p])};
`endif
            edge_lane = lane_view;
            stream.ready = pre.ready;
            stream.sampled_policy = pre.policy;
            stream.sampled_run_enable = pre.run_enable;
`ifndef TM20_COMPONENT
            packets.pins = sample_packets(pre);
            captured_bindings = frame_slot_write;
            cleared_bindings = frame_slot_clear;
            slot_capture_data = frame_slot_bus;
            old_frame_slots = frame_slot_state;
            old_queue_depth = queue_depth;
            committed_append = queue_append_enable;
            committed_pop = queue_pop_enable;
`endif
            if (!stream.reset_assertion)
                clk = 1;
            #1ns;
            for (int p = 0; p < N_RX; p++) begin
                if (edge_lane[p].owner_insert)
                    pre.installed_owner[p] = owner_destination[p];
                if (edge_lane[p].abort_mark)
                    pre.abort_mark[p] = abort_destination[p];
                if (rst_n && (lane_view[p].receiving_suffix > lane_view[p].completed_cells ||
                    ((!lane_view[p].assembling || lane_view[p].draining) && lane_view[p].receiving_suffix != 0))) begin
                    pre.settled = sample_state();
                    pre.settled_edge = edge_number;
                    $display("RECEIVING_STAGE_SUFFIX_SAMPLE %h", pre);
                    $fatal(1, "RECEIVING_STAGE_SUFFIX edge=%0d ingress=%0d completed=%0d receive_suffix=%0d drain=%0b",
                           edge_number, p, lane_view[p].completed_cells, lane_view[p].receiving_suffix,
                           lane_view[p].draining);
                end
            end
`ifndef TM20_COMPONENT
            if (rst_n) begin
                for (int q = 0; q < N_Q; q++)
                    if (int'(queue_depth[q]) != int'(old_queue_depth[q]) +
                        int'(committed_append[q]) - int'(committed_pop[q]))
                        $fatal(1, "QUEUE_SETTLED_DEPTH edge=%0d qid=%0d", edge_number, q);
                for (int p = 0; p < N_TX; p++)
                    for (int s = 0; s < tm_scheduler_pkg::FRAME_SLOTS; s++) begin
                        if (captured_bindings[p][s] && frame_slot_state[p][s] != slot_capture_data[p][s])
                            $fatal(1, "BIND_PHYSICAL_WRITE edge=%0d lane=%0d slot=%0d", edge_number, p, s);
                        if (!captured_bindings[p][s] && cleared_bindings[p][s] && frame_slot_state[p][s].present)
                            $fatal(1, "BIND_PHYSICAL_CLEAR edge=%0d lane=%0d slot=%0d", edge_number, p, s);
                        if (!captured_bindings[p][s] && !cleared_bindings[p][s] &&
                            frame_slot_state[p][s] != old_frame_slots[p][s])
                            $fatal(1, "BIND_UNEXPECTED_SLOT_UPDATE edge=%0d lane=%0d slot=%0d", edge_number, p, s);
                    end
            end
            tx_pre.settled_slots = slot_states;
            for (int p = 0; p < N_TX; p++)
                for (int s = 0; s < DATA_SLOTS; s++)
                    if (tx_pre.captured[p][s])
                        tx_pre.stored_capture_data = slot_data[p][s];
`else
            packets.pins = '0;
            for (int p = 0; p < N_TX; p++)
                if (rst_n && !stream.reset_assertion && `TM20_DATAPATH.caller_dispatch[p].present)
                    packets.pins.dispatch[p] = '{1, 32'(`TM20_DATAPATH.caller_dispatch[p].qid),
                                                  32'(`TM20_DATAPATH.caller_dispatch[p].desc)};
`endif
            transport.pins = tx_pre;
            trace.pins = pre;
            trace.settled = sample_state();
            // Preview the next decision without adding an event to the edge stream.
            trace.next_decision = decision_at(0);
            trace.next_reservation = reservation_at(0);
            trace.settled_edge = edge_number;
            stream.drained = idle;
            trace.rst_n = rst_n;
            if (!stream.reset_assertion)
                trace.clk = 1;
            #3ns;
            trace.clk = 0;
            clk = 0;
            edge_number++;
            stream.answered_id = stream.request_id;
        end
    end
    `undef TM20_POOLS
    `undef TM20_SYSTEM
    `undef TM20_RX
