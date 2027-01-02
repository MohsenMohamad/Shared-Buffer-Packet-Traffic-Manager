    class ingress_production_bins extends uvm_subscriber #(sampled_edge);
        virtual ingress_packet_observe_if packets;
        virtual ingress_transport_if transport;
        bit found[string];
        bit descriptor_seen[DESCS];
        int queued[QUEUES];
        int ports;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void record(string identity);
            found[identity] = 1;
        endfunction

        function void write(sampled_edge item);
            edge_t e;
            int rank, returns;
            bit rejected;
            e = item.record;
            if (e.reset_assertion)
                queued = '{default:0};
            if (!e.rst_n || !e.old.initialized || !e.old.running)
                return;
            for (int p = 0; p <= ports; p++) begin
                if (e.pool_return[p].present) begin
                    returns++;
                    record($sformatf("return_lane/%0d/%0b/%0b", p, e.pool_return[p].has_cell,
                                     e.pool_return[p].done));
                end
            end
            for (int j = 0; j < ports; j++) begin
                int p;
                if (!e.decision[j].present)
                    continue;
                p = int'(e.decision[j].ingress_port);
                record($sformatf("admission/%0d/%0d/%0b/%0d/%0d", j, rank, rejected,
                                 e.decision[j].result, returns));
                record($sformatf("capture_staging_admission/%0d/%0d/%0d/%0d",
                    e.old.capture_depth[p], e.old.stage_depth[p], e.decision[j].result,
                    e.decision[j].reason));
                rejected |= !e.reserve[j].present;
                rank += int'(e.reserve[j].present);
            end
            for (int p = 0; p < ports; p++) begin
                if (e.abort_mark[p].present) begin
                    bit overlapping_write;
                    overlapping_write = e.write_accept && e.write_grant.descriptor == e.abort_mark[p].descriptor;
                    record($sformatf("abort/%0d/%0b/%0b/%0d", e.abort_mark[p].assigned_cells,
                                     overlapping_write, e.popped[p].beat.last,
                                     $countones(e.old.cleanup_pending)));
                end
                if (e.status_insert[p] || e.status_pop[p] || (|e.status_ready_write[p]))
                    record($sformatf("disposition/%0d/%0b/%0b/%0d/%0b", e.old.status_depth[p],
                                     e.status_insert[p], e.status_pop[p], $countones(e.status_ready_write[p]),
                                     e.status_insert[p] && e.old.status_tail[p] == 3'(RX_DISPOSITION_DEPTH-1)));
                if (e.installed_owner[p].present) begin
                    int d;
                    d = int'(e.installed_owner[p].descriptor);
                    record($sformatf("descriptor_reuse/%0d/%0b/%0d", p, descriptor_seen[d],
                                    e.old.status_depth[p]));
                    descriptor_seen[d] = 1;
                end
            end
            if (e.queue_append.present) begin
                int q, old_credit, threshold, after_credit;
                q = int'(e.queue_append.qid);
                old_credit = int'(e.old.pool.held[q]);
                after_credit = int'(e.settled.pool.held[q]);
                threshold = int'(e.policy.threshold[q]);
                record($sformatf("credit_threshold/%0d/%0d/%0d/%0b/%0d", old_credit < threshold ? 0 :
                                 old_credit == threshold ? 1 : 2, after_credit < threshold ? 0 :
                                 after_credit == threshold ? 1 : 2, e.queue_append.original_ecn,
                                 e.queue_append.mark, returns));
            end
            if (transport != null && packets != null)
                sample_composition(e, transport.pins, packets.pins, returns);
        endfunction

        function void sample_composition(edge_t e, transport_edge_t tx, packet_edge_t packet_batch, int returns);
            for (int p = 0; p < ports; p++) begin
                int occupied;
                dispatch_t old_head;
                old_head = packet_batch.dispatch[p];
                for (int s = 0; s < DATA_SLOTS; s++)
                    occupied += int'(tx.old_slots[p][s] != tm_memory_tx_pkg::FREE);
                if ((|tx.reserved[p]) || (|tx.captured[p]) || (|tx.retired[p]))
                    record($sformatf("tx_slots/%0d/%0b/%0b/%0b/%0b", occupied, (|tx.reserved[p]),
                                     (|tx.captured[p]), (|tx.retired[p]), e.cleanup.present));
                if (e.queue_append.present && p == int'(e.queue_append.qid) / CLASS_COUNT)
                    record($sformatf("publication_pop/%0b/%0b/%0d", old_head.present,
                                     e.queue_append.mark, returns));
                if (old_head.present) begin
                    if (e.queue_append.present && e.queue_append.qid == old_head.qid &&
                        e.queue_append.descriptor != old_head.descriptor && queued[old_head.qid] == 1)
                        record("WRITE-PUBLISH-RETURN/publication_with_old_singleton_pop");
                    queued[old_head.qid]--;
                end
            end
            if (e.queue_append.present)
                queued[e.queue_append.qid]++;
            if (e.link_append.present || tx.link.present || e.cleanup_lookup.present)
                record($sformatf("link_ports/%0b/%0b/%0b", e.link_append.present,
                                 tx.link.present, e.cleanup_lookup.present));
            if (e.link_append.present && tx.link.present && e.cleanup_lookup.present &&
                e.link_append.predecessor != tx.link.address &&
                e.link_append.predecessor != e.cleanup_lookup.address &&
                tx.link.address != e.cleanup_lookup.address)
                record("WRITE-PUBLISH-RETURN/append_with_distinct_tx_and_abort_lookup");
        endfunction

        function void report(string path);
            int descriptor;
            if (path == "")
                return;
            descriptor = $fopen(path, "w");
            if (descriptor == 0)
                `uvm_fatal("PRODUCTION_COVERAGE", "Cannot write checked coverage observations")
            foreach (found[identity])
                $fdisplay(descriptor, "%s", identity);
            $fclose(descriptor);
        endfunction
    endclass
