    function automatic ingress_t overlap_word(int frame_id, int length, int beat, int queue_class);
        ingress_t word;
        word.valid = 1;
        word.metadata = '{16'(length), 8'd0, 8'(queue_class), 16'(frame_id), 2'd0};
        for (int b = 0; b < 8; b++) begin
            word.beat.data[b*8 +: 8] = 8'(17 * frame_id + 8 * beat + b);
            word.beat.keep[b] = 8 * beat + b < length;
        end
        word.beat.last = 8 * (beat + 1) >= length;
        return word;
    endfunction

    function automatic string check_packet_publication_overlap(bit bypass_new);
        ingress_e2e_pkg::ingress_e2e_scoreboard packet_monitor;
        ingress_e2e_pkg::packet_edge_t pins;
        publication_t old_record, new_record;
        string alarm;
        packet_monitor = new(profile);
        old_record = '{1, 0, 0, 0, 11, 1, 16'd60, 16'd1, 2'd0, 0};
        new_record = '{1, 1, 1, 0, 4, 1, 16'd60, 16'd2, 2'd0, 0};

        for (int edge_number = 0; edge_number <= 28; edge_number++) begin
            pins = '0;
            pins.active = 1;
            if (edge_number < 8) begin
                for (int p = 0; p < 2; p++) begin
                    pins.ingress[p] = overlap_word(p + 1, 60, edge_number, 0);
                    pins.ingress_ready[p] = 1;
                    if (edge_number == 1)
                        pins.admission[p] = '{1, 1, p};
                end
            end
            case (edge_number)
                10: pins.publication = old_record;
                11: begin
                    pins.publication = new_record;
                    pins.binding[0] = bypass_new ? new_record : old_record;
                    pins.dispatch[0] = '{1, 0, pins.binding[0].descriptor};
                    if (packet_monitor.published[0].entries.size() != 1)
                        return "OVERLAP_OLD_SINGLETON";
                end
                12: begin
                    pins.binding[0] = new_record;
                    pins.dispatch[0] = '{1, 0, 1};
                end
                default: begin end
            endcase
            if (edge_number inside {[13:28]}) begin
                ingress_t word;
                int id;
                id = (edge_number - 13) / 8;
                word = overlap_word(id + 1, 60, (edge_number - 13) % 8, 0);
                pins.egress[0] = '{1, word.beat, '{id, 0, 0, 16'd60, 16'(id + 1), 2'd0, 1'b0}, id};
                pins.egress_ready[0] = 1;
            end
            alarm = packet_monitor.observe(pins);
            if (edge_number == 11)
                $display("TM18_PUBLICATION_POP_TRACE profile=%0d bypass=%0b sample=%h alarm=%s",
                         profile, bypass_new, pins, alarm);
            if (alarm != "")
                return edge_number == 11 ? alarm : "OVERLAP_WRONG_ALARM_EDGE";
        end
        return packet_monitor.delivered_packets == 2 ? packet_monitor.finish() : "OVERLAP_EGRESS_MISSING";
    endfunction

    task automatic check_lookup_overlap(bit corrupt_successor);
        ingress_live_fixture fixture;
        ingress_oracle reference;
        ingress_payload_responder memory;
        ingress_t [PORTS-1:0] offered;
        edge_t pins;
        policy_t policy;
        int unsigned tx_addresses[$];
        lookup_t tx_lookup, abort_lookup;
        string alarm;
        fixture = new(profile);
        reference = new(profile);
        memory = new(1);
        for (int q = 0; q < width_ports * CLASS_COUNT; q++) begin
            policy.limit[q] = 11'(fixture.cells);
            policy.threshold[q] = 1;
        end
        for (int edge_number = 0; edge_number < 5; edge_number++) begin
            pins = fixture.advance(edge_number >= 3, edge_number == 0, edge_number >= 4,
                                   policy, offered, '0);
            alarm = reference.observe(pins);
            if (alarm != "")
                $fatal(1, "Lookup setup rejected %s", alarm);
        end
        // Give the independent TX caller one old two-cell descriptor.
        for (int i = 0; i < 13; i++) begin
            offered[0] = i < 9 ? overlap_word(11, 65, i, 0) : ingress_t'('0);
            pins = fixture.advance(1, 0, 1, policy, offered, '0);
            alarm = reference.observe(pins);
            if (alarm != "" || (offered[0].valid && !pins.capture[0]))
                $fatal(1, "Lookup owner prehistory rejected %s", alarm);
            if (pins.ram_write.present)
                tx_addresses.push_back(pins.ram_write.address);
            memory.commit(pins.ram_write, pins.link_append, 0, 0);
        end
        if (tx_addresses.size() != 2)
            $fatal(1, "No independently checked TX chain");
        tx_lookup = memory.lookup(1, tx_addresses[0]);
        if (tx_lookup.successor != tx_addresses[1])
            $fatal(1, "The old TX links disagree with committed physical placement");

        for (int tick = 0; tick <= 19; tick++) begin
            offered = '0;
            if (tick < 16)
                offered[0] = overlap_word(12, 192, tick, 1);
            if (tick == 17) begin
                offered[0] = overlap_word(12, 192, 16, 1);
                offered[0].beat.last = 1;
            end
            if (tick inside {[9:17]})
                offered[1] = overlap_word(13, 65, tick - 9, 2);
            pins = fixture.advance(1, 0, 1, policy, offered, '0);
            alarm = reference.observe(pins);
            if (alarm != "" || ((pins.capture & {offered[3].valid, offered[2].valid,
                                                 offered[1].valid, offered[0].valid}) !=
                                {offered[3].valid, offered[2].valid, offered[1].valid, offered[0].valid}))
                $fatal(1, "Lookup overlap setup rejected %s at %0d", alarm, pins.pre_edge);
            if (tick == 19) begin
                // This caller read is deliberately independent of RX's
                // lookup and link append. Read its old address before
                // applying the independently observed append below.
                tx_lookup = memory.lookup(1, tx_addresses[0]);
                abort_lookup = memory.lookup(pins.cleanup_lookup.present, pins.cleanup_lookup.address);
                if (!pins.link_append.present || !pins.cleanup_lookup.present ||
                    abort_lookup != pins.cleanup_lookup ||
                    pins.link_append.predecessor == pins.cleanup_lookup.address ||
                    pins.link_append.predecessor == tx_lookup.address ||
                    pins.cleanup_lookup.address == tx_lookup.address ||
                    pins.link_append.successor == tx_addresses[1] ||
                    pins.cleanup_lookup.successor == tx_addresses[1])
                    $fatal(1, "No distinct simultaneous lookup and append at %0d", pins.pre_edge);
                if (corrupt_successor)
                    tx_lookup.successor ^= 1;
                alarm = tx_lookup.successor == tx_addresses[1] ? "" : "TX_LOOKUP_SUCCESSOR";
                $display("TM18_LINK_OVERLAP_TRACE profile=%0d edge=%0d corrupt=%0b sample=%h tx_lookup=%h alarm=%s",
                         profile, pins.pre_edge, corrupt_successor, pins, tx_lookup, alarm);
                if (alarm != (corrupt_successor ? "TX_LOOKUP_SUCCESSOR" : ""))
                    $fatal(1, "Unexpected independent TX lookup result");
            end
            memory.commit(pins.ram_write, pins.link_append, 0, 0);
        end
        repeat (32) begin
            pins = fixture.advance(1, 0, 1, policy, '0, '1);
            alarm = reference.observe(pins);
            if (alarm != "")
                $fatal(1, "Overlap drain failed %s", alarm);
        end
        if (reference.finish() != "")
            $fatal(1, "Overlap did not drain");
    endtask

    task automatic qualify_committed_overlaps();
        if (check_packet_publication_overlap(0) != "" ||
            check_packet_publication_overlap(1) != "E2E_QUEUE_ORDER")
            $fatal(1, "Old singleton publication/pop qualification failed");
        gate.observe(0, WRITE_RETURN, "publication_with_old_singleton_pop");

        check_lookup_overlap(0);
        check_lookup_overlap(1);
        gate.observe(0, WRITE_RETURN, "append_with_distinct_tx_and_abort_lookup");
        $display("TM18_COMMITTED_OVERLAP_PASS profile=%0d", profile);
    endtask
