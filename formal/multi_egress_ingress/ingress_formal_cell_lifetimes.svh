    if (CHECK_GROUP inside {153, 154, 155}) begin : g_cell_lifetimes
        cell_id_t [1:0] address;
        logic [1:0] assigned, born, returned;
        desc_id_t [1:0] descriptor;
        cell_count_t [1:0] ordinal;
        assign address[0] = link_witness;
        assign address[1] = adjacent_witness;

        wire [N_CELL-1:0] free_bits = dut.pooled.pools.cells.free_bits;
        wire rx_id_t writer = dut.rx.write_grant.ingress;
        logic [N_RX-1:0] takes;
        logic [N_RX-1:0] noninitial;
        cell_count_t [N_RX-1:0] written_ordinal;
        cell_id_t [N_RX-1:0] old_tail;
        for (genvar p = 0; p < N_RX; p++) begin : g_writer
            `define TM20_CELL_LANE dut.rx.g_ingress[p].lane
            assign takes[p] = `TM20_CELL_LANE.write_take;
            assign written_ordinal[p] = `TM20_CELL_LANE.staged_head.position;
            assign noninitial[p] = written_ordinal[p] != 0;
            assign old_tail[p] = `TM20_CELL_LANE.chain_q.tail;
            `undef TM20_CELL_LANE
        end

        for (genvar i = 0; i < 2; i++) begin : g_address
            logic [N_TX:0] return_lanes;
            for (genvar lane = 0; lane <= N_TX; lane++) begin : g_return
                assign return_lanes[lane] = dut.pooled.pools.cell_present[lane] &&
                    dut.pooled.pools.return_cell[lane] == address[i];
            end
            assign born[i] = ram_write.enable && ram_write.address == address[i];
            assign returned[i] = dut.pooled.pools.ready && (|return_lanes);

            // A reset or a physical return ends the observed lifetime.
            // Metadata in an inactive record has no meaning. No epoch number
            // is needed to distinguish two successive writes at an address.
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    assigned[i] <= 0;
                else if (returned[i])
                    assigned[i] <= 0;
                else if (born[i])
                    assigned[i] <= 1;
            end
            always @(posedge clk) if (born[i]) begin
                descriptor[i] <= staged_desc[writer];
                ordinal[i] <= written_ordinal[writer];
            end

            if (CHECK_GROUP == 153) begin : g_event_correspondence
                always @(posedge clk) if (history && rst_n) begin
                    a_observed_assignment_matches_bitmap: assert (assigned[i] == !free_bits[address[i]]);
                    a_physical_write_consumes_old_free_address: assert (!born[i] || !assigned[i]);
                end
            end
        end

        // Group 122 guarantees that the old tail names the last accepted
        // write for the selected staged prefix. Predict the link from the
        // accepted data write and that old tail, independently of link RAM.
        wire expects_append = ram_write.enable && takes[writer] && noninitial[writer];
        wire writes_predecessor_link = expects_append && old_tail[writer] == address[0];
        wire writes_pair = writes_predecessor_link && born[1] && address[0] != address[1];
        wire joins_live_ordinal = assigned[0] && descriptor[0] == staged_desc[writer] &&
            int'(ordinal[0]) + 1 == int'(written_ordinal[writer]);
        wire cell_append_t append = dut.pooled.system.link_append;
        wire cell_lookup_t tx_lookup = dut.pooled.system.tx_lookup;
        wire cell_lookup_t cleanup_lookup = dut.pooled.system.abort_lookup;
        logic pair_live;

        // A stored link becomes a current-generation edge at its accepted
        // successor write. Endpoint reuse or a different append ends this
        // observation. The joint proof must discharge source attribution
        // at append and rule out replacement while a lookup still needs it.
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                pair_live <= 0;
            else if ((|returned) || born[0])
                pair_live <= 0;
            else if (writes_predecessor_link || born[1])
                pair_live <= writes_pair && joins_live_ordinal;
        end

        always @(posedge clk) if (history && rst_n) begin
            a_write_appends_from_expected_prefix_tail: assert (
                append.enable == expects_append && (!expects_append ||
                {append.predecessor, append.successor} == {old_tail[writer], ram_write.address}));
            if (CHECK_GROUP == 153) begin
                a_one_physical_writer_matches_acceptance: assert (
                    ram_write.enable == dut.write_accept && $countones(takes) == int'(ram_write.enable) &&
                    (!ram_write.enable || (takes[writer] && ram_write.address == dut.write_id)));
                a_pair_is_current_adjacent_assignment: assert (!pair_live || ((&assigned) &&
                    descriptor[0] == descriptor[1] && int'(ordinal[1]) == int'(ordinal[0]) + 1));
            end
            a_pair_link_reads_accepted_successor: assert (!pair_live ||
                (dut.pooled.system.links.successors[address[0]] == address[1] &&
                 (!tx_lookup.enable || tx_lookup.address != address[0] ||
                     dut.pooled.system.tx_next == address[1]) &&
                 (!cleanup_lookup.enable || cleanup_lookup.address != address[0] ||
                     dut.cleanup_next == address[1])));
            if (CHECK_GROUP == 155)
                c_pair_lookup_after_accepted_append: cover (pair_live &&
                    tx_lookup.enable && tx_lookup.address == address[0]);
        end
    end

    if (CHECK_GROUP == 165 && PROFILE == SMALL) begin : g_return_ordinal
        localparam int BEATS_PER_CELL = CELL_W / DATA_W;
        logic [N_TX:0] returns, completes;
        logic [N_RX-1:0] grants, cleanup_live;
        logic [N_TX-1:0] active_tx, waiting_tx, binds_tx;
        logic descriptor_live;
        cell_count_t retired_cells;
        for (genvar p = 0; p < N_RX; p++) begin : g_grant
            assign grants[p] = dut.reserve_commit[p] && dut.grant_desc[p] == witness;
        end
        for (genvar p = 0; p <= N_TX; p++) begin : g_ports
            assign returns[p] = dut.pooled.pools.cell_present[p] && dut.pooled.pools.return_desc[p] == witness;
            assign completes[p] = dut.pooled.pools.desc_present[p] && dut.pooled.pools.return_desc[p] == witness;
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                descriptor_live <= 0;
                retired_cells <= '0;
            end else if (|grants) begin
                descriptor_live <= 1;
                retired_cells <= '0;
            end else begin
                if (|completes)
                    descriptor_live <= 0;
                if (|returns)
                    retired_cells <= retired_cells + 1'b1;
            end
        end
        for (genvar p = 0; p < N_RX; p++) begin : g_reclaim
            `define TM20_ORD_RECLAIM dut.rx.g_ingress[p].lane
            wire owned_here = pending[p] && `TM20_ORD_RECLAIM.cleanup_q.owner.desc == witness;
            wire takes = `TM20_ORD_RECLAIM.cleanup_take && cleanup_remaining[p] != 0;
            wire installs = mark[p] && abort_desc[p] == witness;
            cell_count_t reclaimed;
            assign cleanup_live[p] = owned_here;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    reclaimed <= '0;
                else if (installs)
                    reclaimed <= '0;
                else if (owned_here && takes)
                    reclaimed <= reclaimed + 1'b1;
            end
            always @(posedge clk) if (history && rst_n) begin
                // Installed cleanup identity and nonterminal retention (17).
                assume (!(mark[p] && pending[p]));
                // The small descriptor partition and group 102 give a live
                // RX owner before the mark or an allocation on that edge.
                if (installs) begin
                    assume ((|grants) || !dut.pooled.pools.descriptors.free_bits[witness]);
                    assume (!(|{cleanup_live, active_tx, returns, completes}));
                end
                if ($past(rst_n) && owned_here && !$past(owned_here))
                    assume ($past(installs));
                a_cleanup_frontier_matches_descriptor_retirement: assert (!owned_here ||
                    (descriptor_live && retired_cells == reclaimed));
                a_cleanup_physical_return_uses_installed_descriptor: assert (!(owned_here && takes) || returns[N_TX]);
            end
            `undef TM20_ORD_RECLAIM
        end
        for (genvar p = 0; p < N_TX; p++) begin : g_tx
            wire queue_binding_t frame = dut.pooled.system.active_owner[p];
            wire queue_binding_t successor = dut.pooled.system.next_owner[p];
            wire queue_binding_t binds = dut.pooled.system.binding[p];
            wire tx_cell_t head = dut.pooled.system.controller.g_tx[p].head_cell;
            wire owner_here = frame.present && frame.desc == witness;
            wire successor_here = successor.present && successor.desc == witness;
            wire new_binding = binds.present && binds.desc == witness;
            wire [31:0] packet_beats = (int'(frame.metadata.length)+7)/8;
            wire [31:0] remaining = int'(dut.pooled.system.remaining[p]);
            wire accepted = egress[p].valid && egress_ready[p];
            wire terminal = accepted && egress[p].beat.last;
            assign active_tx[p] = owner_here;
            assign waiting_tx[p] = successor_here;
            assign binds_tx[p] = new_binding;
            always @(posedge clk) if (history && rst_n) begin
                // Groups 49 and 68 supply old roles and beat progress. The
                // small queue proof carries legal publication shape to binding.
                assume (!frame.present || (legal_published_shape(int'(frame.metadata.length), frame.metadata.cells) &&
                    remaining > 0 && remaining <= packet_beats));
                // Use the proven ordered active/successor handoff from group
                // 49 and small descriptor group 105 at each sampled edge.
                assume (!binds.present || !successor.present);
                if ($past(rst_n)) begin
                    assume (owner_here == $past(terminal ? successor_here || new_binding :
                        owner_here || (!frame.present && new_binding)));
                    assume (successor_here == $past(!terminal && (successor_here ||
                        (frame.present && new_binding))));
                end
                assume (completes[p] == (terminal && owner_here));
                a_waiting_frame_has_no_retirement: assert (!successor_here ||
                    (descriptor_live && retired_cells == 0));
                assume (!owner_here || dut.pooled.tx_present[p] ==
                    (accepted && (terminal || (packet_beats - remaining + 1) % BEATS_PER_CELL == 0)));
                assume (!dut.pooled.tx_present[p] || frame.present && head.desc == frame.desc &&
                    int'(head.position) == (packet_beats - remaining) / BEATS_PER_CELL &&
                    (terminal || ((packet_beats - remaining + 1) % BEATS_PER_CELL == 0)));
                if ($past(rst_n && owner_here && !terminal) && owner_here)
                    assume (remaining == $past(remaining) - int'($past(accepted)));
                if ($past(rst_n) && owner_here && !$past(owner_here))
                    assume (remaining == packet_beats);

                a_tx_physical_return_names_the_active_ordinal: assert (!returns[p] ||
                    (owner_here && int'(head.position) == int'(retired_cells)));
                a_active_frame_frontier_matches_descriptor_retirement: assert (!owner_here ||
                    (descriptor_live && int'(retired_cells) == (packet_beats - remaining) / BEATS_PER_CELL));
            end
        end
        always @(posedge clk) if (history && rst_n) begin
            // Joint small descriptor ownership supplies phase exclusivity.
            assume ($onehot0({cleanup_live, active_tx, waiting_tx}));
            assume ($onehot0(binds_tx));
            // A dispatch transfers an old queued descriptor, so the watched
            // ID is not retiring, in a TX frame, or free on that edge (105).
            if (|binds_tx)
                assume (!dut.pooled.pools.descriptors.free_bits[witness] &&
                    !(|{cleanup_live, active_tx, waiting_tx, returns, completes}));
            assume (!(|grants) || dut.pooled.pools.descriptors.free_bits[witness]);
            assume (!(|completes) || !dut.pooled.pools.descriptors.free_bits[witness]);
            a_descriptor_observer_matches_bitmap: assert (
                descriptor_live == !dut.pooled.pools.descriptors.free_bits[witness]);
            a_preconsumer_descriptor_has_no_retirement: assert (!descriptor_live ||
                (|{cleanup_live, active_tx}) || retired_cells == 0);
        end
    end

    if (CHECK_GROUP inside {165, 169, 170} && PROFILE == SMALL) begin : g_physical_return_boundary
        localparam int BEATS_PER_CELL = CELL_W / DATA_W;
        for (genvar p = 0; p < N_TX; p++) begin : g_lane
            wire queue_binding_t owner = dut.pooled.system.active_owner[p];
            wire [31:0] total_beats = (int'(owner.metadata.length) + 7) / 8;
            wire [31:0] remaining = int'(dut.pooled.system.remaining[p]);
            wire accepts = egress[p].valid && egress_ready[p];
            wire last = egress[p].beat.last;
            wire needs_return = owner.present && accepts &&
                (last || (total_beats - remaining + 1) % BEATS_PER_CELL == 0);
            always @(posedge clk) if (history && rst_n) begin
                // Use the accepted serializer boundary (68). Still check
                // that the pool sees that boundary and the active descriptor.
                if (CHECK_GROUP == 165)
                    assume (needs_return == dut.pooled.tx_present[p]);
                a_accepted_cell_boundary_reaches_pool: assert (
                    dut.pooled.pools.cell_present[p] == needs_return &&
                    (!needs_return || dut.pooled.pools.return_desc[p] == owner.desc));
                if (CHECK_GROUP == 170 && p == 0)
                    c_neighbor_returns_terminal_cell: cover (needs_return && last &&
                        owner.metadata.length == 64 && dut.pooled.pools.cell_present[p]);
            end
        end
    end

    if (CHECK_GROUP inside {171, 172, 173}) begin : g_written_publication
        // Hierarchical lane selection is static. The independent typed
        // ingress selector only guards which lane assertions are observed.
        for (genvar p = 0; p < N_RX; p++) begin : g_lane
            `define TM20_PUBLICATION_LANE dut.rx.g_ingress[p].lane
            wire wrote = ram_write.enable && dut.rx.write_grant.ingress == rx_id_t'(p);
            wire staged_cell_t staged = `TM20_PUBLICATION_LANE.staged_head;
            wire receive_owner_t owner = `TM20_PUBLICATION_LANE.owner[staged.slot];
            wire final_write = wrote && staged.final_cell;
            wire publishes = publication.present && publication.metadata.source == rx_id_t'(p);

            logic open_prefix;
            status_slot_t prefix_slot;
            desc_id_t prefix_desc;
            cell_count_t prefix_extent;
            cell_id_t prefix_first, prefix_tail;
            wire next_open = wrote ? !staged.final_cell : open_prefix;
            wire status_slot_t next_slot = wrote ? staged.slot : prefix_slot;
            wire cell_count_t next_extent = wrote ? staged.position + 1'b1 : prefix_extent;
            wire cell_id_t next_first = wrote && staged.position == 0 ? ram_write.address : prefix_first;
            wire mark_uses_prefix = mark[p] && next_open && next_slot == `TM20_PUBLICATION_LANE.abort_slot;
            queue_binding_t finished;
            logic finished_valid;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    open_prefix <= 0;
                    finished_valid <= 0;
                end else begin
                    open_prefix <= next_open && !mark_uses_prefix;
                    finished_valid <= final_write;
                end
            end
            always @(posedge clk) begin
                if (wrote) begin
                    prefix_slot <= staged.slot;
                    prefix_desc <= owner.desc;
                    prefix_extent <= next_extent;
                    prefix_first <= next_first;
                    prefix_tail <= ram_write.address;
                end
                if (final_write) begin
                    finished.present <= 1;
                    finished.desc <= owner.desc;
                    finished.qid <= owner.qid;
                    finished.metadata.source <= rx_id_t'(p);
                    finished.metadata.first_cell <= next_first;
                    finished.metadata.cells <= next_extent;
                    finished.metadata.length <= `TM20_PUBLICATION_LANE.status_metadata[staged.slot].length;
                    finished.metadata.tag_value <= `TM20_PUBLICATION_LANE.status_metadata[staged.slot].tag_value;
                    finished.metadata.original_ecn <= `TM20_PUBLICATION_LANE.status_metadata[staged.slot].original_ecn;
                    finished.metadata.mark_request <= 0;
                end
            end

            always @(posedge clk) if (history && rst_n && ingress_witness == rx_id_t'(p)) begin
                if (CHECK_GROUP == 171) begin
                    // Accepted-write source, old staged ordinal and slot
                    // geometry (122), and terminal extent at final write (133).
                    assume (wrote == `TM20_PUBLICATION_LANE.write_take);
                    assume (!wrote || staged.position == (`TM20_PUBLICATION_LANE.chain_q.present ?
                        `TM20_PUBLICATION_LANE.chain_q.assigned : '0));
                    assume (!wrote || staged.position == 0 ||
                        staged.slot == `TM20_PUBLICATION_LANE.chain_q.slot);
                    assume (!final_write || owner.cells == next_extent);
                    assume (!wrote || !`TM20_PUBLICATION_LANE.owner_insert ||
                        `TM20_PUBLICATION_LANE.status_tail_q != staged.slot);
                    if (`TM20_PUBLICATION_LANE.chain_q.present)
                        assume (!`TM20_PUBLICATION_LANE.owner_insert ||
                            `TM20_PUBLICATION_LANE.status_tail_q != `TM20_PUBLICATION_LANE.chain_q.slot);
                    a_open_prefix_is_the_accepted_write_history: assert (
                        open_prefix == `TM20_PUBLICATION_LANE.chain_q.present &&
                        (!open_prefix || {prefix_slot, prefix_extent, prefix_first, prefix_tail, prefix_desc} ==
                            {`TM20_PUBLICATION_LANE.chain_q.slot, `TM20_PUBLICATION_LANE.chain_q.assigned,
                             `TM20_PUBLICATION_LANE.chain_q.head, `TM20_PUBLICATION_LANE.chain_q.tail,
                             `TM20_PUBLICATION_LANE.owner[prefix_slot].desc}));
                    if ($past(rst_n && mark[p]))
                        a_abort_carries_the_written_prefix: assert (pending[p] &&
                            cleanup_remaining[p] == ($past(mark_uses_prefix) ? $past(next_extent) : '0) &&
                            (!$past(mark_uses_prefix) || (cleanup_head[p] == $past(next_first) &&
                                `TM20_PUBLICATION_LANE.cleanup_q.owner.desc == $past(
                                    wrote ? owner.desc : prefix_desc))));
                end
                a_publication_is_the_completed_write_history: assert (publishes == (active && finished_valid) &&
                    (!publishes || {publication.desc, publication.qid,
                     publication.metadata.source, publication.metadata.first_cell, publication.metadata.cells,
                     publication.metadata.length, publication.metadata.tag_value,
                     publication.metadata.original_ecn} ==
                    {finished.desc, finished.qid, finished.metadata.source, finished.metadata.first_cell,
                     finished.metadata.cells, finished.metadata.length, finished.metadata.tag_value,
                     finished.metadata.original_ecn}));
                if (CHECK_GROUP == 173 && p == 0)
                    c_neighbor_publishes_accepted_write_history: cover (publishes && finished_valid &&
                        publication.metadata.length == 72 && publication.metadata.cells == 2);
            end
            `undef TM20_PUBLICATION_LANE
        end
    end

    if (CHECK_GROUP inside {174, 177, 178, 179} && PROFILE == SMALL) begin : g_published_frame_lifetime
        `define TM20_LIFETIME_QUEUE dut.pooled.system.scheduler.queues
        wire queue_head_t head = `TM20_LIFETIME_QUEUE.head[queue_witness];
        wire publishes = publication.present && publication.desc == witness;
        wire physical_head = head.present && head.desc == witness;
        logic [N_TX-1:0] pops, active_here, waiting_here;
        logic [N_TX:0] descriptor_returns;
        for (genvar lane = 0; lane <= N_TX; lane++) begin : g_return
            assign descriptor_returns[lane] = dut.pooled.pools.desc_present[lane] &&
                dut.pooled.pools.return_desc[lane] == witness;
        end
        logic queued, generation_valid;
        queue_binding_t published_generation;

        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                queued <= 0;
                generation_valid <= 0;
            end else begin
                if (publishes)
                    queued <= 1;
                else if (|pops)
                    queued <= 0;
                if (publishes)
                    generation_valid <= 1;
                else if (|descriptor_returns)
                    generation_valid <= 0;
            end
        end
        always @(posedge clk) if (publishes)
            published_generation <= publication;

        for (genvar p = 0; p < N_TX; p++) begin : g_egress
            wire queue_binding_t binding = dut.pooled.system.binding[p];
            wire queue_binding_t first = dut.pooled.system.active_owner[p];
            wire queue_binding_t second = dut.pooled.system.next_owner[p];
            wire queue_head_t old_head = `TM20_LIFETIME_QUEUE.head[binding.qid];
            wire terminal = egress[p].valid && egress_ready[p] && egress[p].beat.last;
            wire tm_scheduler_pkg::slot_index_t active_bank = dut.pooled.system.active_index[p];
            wire tm_scheduler_pkg::slot_index_t binding_bank = !first.present || terminal ? active_bank : ~active_bank;
            wire queue_binding_t [tm_scheduler_pkg::FRAME_SLOTS-1:0] banks = dut.pooled.system.scheduler.slots[p];
            wire pops_here = pops[p];
            assign pops[p] = binding.present && binding.desc == witness;
            assign active_here[p] = first.present && first.desc == witness;
            assign waiting_here[p] = second.present && second.desc == witness;

            if (CHECK_GROUP == 174) begin : g_proof
                always @(posedge clk) if (history && rst_n) begin
                    // Small FP-QUEUE/FP-ORDER under group 105's old partition
                    // and fresh publication gives the live old head and its
                    // metadata. Use it as the input of the binding transport.
                    if (pops_here)
                        assume (queued && int'(binding.qid) / N_CLASS == p &&
                            binding.qid == published_generation.qid &&
                            old_head.present && old_head.desc == witness &&
                            old_head.metadata == published_generation.metadata);
                    assume (descriptor_returns[p] == (active_here[p] && terminal));
                    // Groups 49 and 105 supply valid role handoff. These
                    // recurrences do not assume a bank's generation payload.
                    assume (!binding.present || !second.present);
                    if ($past(rst_n)) begin
                        assume (active_here[p] == $past(terminal ? waiting_here[p] || pops_here :
                            active_here[p] || (!first.present && pops_here)));
                        assume (waiting_here[p] == $past(!terminal && (waiting_here[p] ||
                            (first.present && pops_here))));
                    end
                    if (egress_witness == tx_id_t'(p)) begin
                        a_dispatch_carries_the_live_publication: assert (!pops_here ||
                            (generation_valid && binding.metadata == old_head.metadata));
                        a_active_bank_carries_the_live_publication: assert (!active_here[p] ||
                            (generation_valid && first == published_generation));
                        a_successor_bank_carries_the_live_publication: assert (!waiting_here[p] ||
                            (generation_valid && second == published_generation));
                    end
                end
            end
            always @(posedge clk) if (history && rst_n && egress_witness == tx_id_t'(p)) begin
                if ($past(rst_n && pops_here))
                    a_committed_binding_reaches_its_physical_bank: assert (
                        banks[$past(binding_bank)] == $past(binding));
                if (CHECK_GROUP == 178 && p == 0)
                    c_neighbor_keeps_the_physical_bank_address: cover ($past(rst_n && pops_here) &&
                        first.present && first.metadata.length == 72 && first == $past(binding));
                if (CHECK_GROUP == 179 && p == 0)
                    c_prefetched_successor_keeps_its_published_generation: cover (
                        $past(rst_n && terminal && waiting_here[p] &&
                            dut.pooled.system.controller.g_tx[p].reader.traversal[~active_bank].position != 0) &&
                        active_here[p] && generation_valid && first == published_generation &&
                        active_bank != $past(active_bank) &&
                        dut.pooled.system.controller.g_tx[p].reader.traversal[active_bank].position != 0);
            end
        end

        if (CHECK_GROUP == 174) begin : g_fifo_applicability
            always @(posedge clk) if (history && rst_n) begin
                // Apply the queue theorem to the watched queue independently
                // of the watched egress, physical cell and descriptor.
                assume (!physical_head || (queued && queue_witness == published_generation.qid &&
                    head.metadata == published_generation.metadata));
                // Ownership is a descriptor-phase premise, independent of the
                // data fields checked here (small FP-DESC group 105).
                assume ($onehot0({queued, active_here, waiting_here}));
                assume (!publishes || !(|{queued, active_here, waiting_here}));
                assume (!(|{queued, active_here, waiting_here}) || !dut.pooled.pools.descriptors.free_bits[witness]);
                a_record_names_the_watched_publication: assert (!generation_valid ||
                    (published_generation.present && published_generation.desc == witness));
                a_live_frame_has_a_publication: assert (!(|{queued, active_here, waiting_here}) || generation_valid);
                a_watched_fifo_head_has_a_live_publication: assert (!physical_head || generation_valid);
                assume (!descriptor_returns[N_TX] || !(|{queued, active_here, waiting_here}));
            end
        end
        `undef TM20_LIFETIME_QUEUE
    end

    if (CHECK_GROUP == 179 && PROFILE == SMALL) begin : g_prefetched_successor_fixture
        logic [1:0] startup = 0;
        logic [4:0] beats_sent;
        ingress_t source;
        localparam admission_policy_t STATIC_POLICY = '{limit: cell_count_t'(N_CELL),
            ecn_threshold: cell_count_t'(1), default: '0};
        always_comb begin
            source = '0;
            if (active && beats_sent < 16) begin
                source.valid = 1;
                source.metadata.length = 64;
                source.metadata.tag_value = 16'(beats_sent[3]);
                source.beat.keep = '1;
                source.beat.last = beats_sent[2:0] == 7;
            end
        end
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                beats_sent <= 0;
            else if (source.valid && ingress_ready[0])
                beats_sent <= beats_sent + 1'b1;
        end
        always @(posedge clk) begin
            if (startup != 2)
                startup <= startup + 1'b1;
            assume (rst_n == (startup == 2) && run_enable == rst_n && !dynamic_policy);
            assume (ingress[0] == source && egress_witness == 0 && witness == 1);
        end
        for (genvar p = 1; p < N_RX; p++) begin : g_idle_lane
            always @(posedge clk) assume (ingress[p] == '0);
        end
        for (genvar q = 0; q < N_Q; q++) begin : g_queue
            always @(posedge clk) assume (policy[q] == STATIC_POLICY);
        end
    end
