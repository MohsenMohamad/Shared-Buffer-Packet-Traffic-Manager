    class ingress_transport_reference;
        int ports, latency, cursor;
        int read_count[DESCS];
        int assigned_address[DESCS][MAX_PACKET_CELLS];
        int assigned_count[DESCS];
        tm_memory_tx_pkg::slot_state_t slots[PORTS][DATA_SLOTS];
        read_record_t cell_ref[PORTS][DATA_SLOTS], due[2];
        int issued, captured, retired;

        function new(int ports, int latency);
            this.ports = ports;
            this.latency = latency;
            clear_epoch();
        endfunction

        function void clear_epoch();
            cursor = 0;
            foreach (read_count[d]) begin
                read_count[d] = 0;
                assigned_count[d] = 0;
            end
            foreach (slots[p,s]) begin
                slots[p][s] = tm_memory_tx_pkg::FREE;
                cell_ref[p][s] = '0;
            end
            foreach (due[i])
                due[i] = '0;
        endfunction

        function slot_state_view_t state_view();
            slot_state_view_t result;
            foreach (slots[p,s])
                result[p][s] = slots[p][s];
            return result;
        endfunction

        function read_record_t next_issue(ingress_e2e_scoreboard packets);
            read_record_t winner;
            winner = '0;
            for (int offset = 0; offset < ports; offset++) begin
                int p;
                bit free_slot;
                p = (cursor + offset) % ports;
                free_slot = 0;
                for (int s = 0; s < DATA_SLOTS; s++)
                    free_slot |= slots[p][s] == tm_memory_tx_pkg::FREE;
                if (free_slot) begin
                    for (int i = 0; i < packets.bound[p].entries.size(); i++) begin
                        captured_packet frame;
                        int d, position;
                        frame = packets.bound[p].entries[i];
                        d = int'(frame.descriptor);
                        position = read_count[d];
                        if (position < int'(frame.stored.cells)) begin
                            winner = '{1, 32'(p), 0, 32'(d), 32'(position),
                                       32'(assigned_address[d][position])};
                            return winner;
                        end
                    end
                end
            end
            return winner;
        endfunction

        function string check_capture(transport_edge_t tr, ingress_e2e_scoreboard packets);
            read_record_t expected;
            slot_mask_t mask;
            expected = due[latency-1];
            mask = '0;
            if (tr.capture.present != expected.present)
                return "TX_DUE_PRESENCE";
            if (expected.present) begin
                captured_packet frame;
                int offset;
                if (tr.capture.port != expected.port || tr.capture.slot != expected.slot)
                    return "TX_DUE_ROUTE";
                mask[expected.port][expected.slot] = 1;
                if (slots[expected.port][expected.slot] != tm_memory_tx_pkg::OUTSTANDING ||
                    cell_ref[expected.port][expected.slot] != expected)
                    return "TX_DUE_OWNER";
                frame = packets.owned[expected.descriptor];
                if (frame == null)
                    return "TX_DUE_STALE";
                offset = int'(expected.position) * 64;
                for (int b = 0; b < 64 && offset + b < frame.bytes.size(); b++)
                    if (tr.capture.data[b*8+:8] != frame.bytes[offset + b])
                        return "TX_DUE_BYTES";
                if (tr.stored_capture_data != tr.capture.data)
                    return "TX_PHYSICAL_CAPTURE_DATA";
            end
            return tr.captured == mask ? "" : "TX_PHYSICAL_CAPTURE_ENABLE";
        endfunction

        function string check_issue(transport_edge_t tr, read_record_t expected);
            slot_mask_t mask;
            lookup_t link;
            mask = '0;
            link = '0;
            if (tr.issue.present != expected.present || tr.read_enable != expected.present)
                return "TX_ISSUE_PRESENCE";
            if (expected.present) begin
                if (tr.issue.port != expected.port || tr.issue.descriptor != expected.descriptor ||
                    tr.issue.position != expected.position || tr.issue.address != expected.address ||
                    tr.read_address != expected.address)
                    return "TX_ISSUE_ROUTE";
                if (tr.issue.slot >= DATA_SLOTS ||
                    slots[expected.port][tr.issue.slot] != tm_memory_tx_pkg::FREE)
                    return "TX_ISSUE_OLD_CREDIT";
                mask[expected.port][tr.issue.slot] = 1;
                if (int'(expected.position) + 1 < assigned_count[expected.descriptor])
                    link = '{1, expected.address,
                             32'(assigned_address[expected.descriptor][expected.position + 1])};
            end
            if (tr.link != link)
                return "TX_LOOKUP";
            return tr.reserved == mask ? "" : "TX_PHYSICAL_RESERVE";
        endfunction

        function string check_presentation(transport_edge_t tr, packet_edge_t packet,
                                          edge_t ingress, ingress_e2e_scoreboard packets,
                                          output slot_mask_t retire);
            retire = '0;
            for (int p = 0; p < ports; p++) begin
                captured_packet frame;
                int data_slot;
                bit beat, final_beat, cell_final;
                data_slot = -1;
                if (packets.bound[p].entries.size() != 0) begin
                    frame = packets.bound[p].entries[0];
                    for (int s = 0; s < DATA_SLOTS; s++) begin
                        if (slots[p][s] == tm_memory_tx_pkg::BUFFERED &&
                            cell_ref[p][s].descriptor == frame.descriptor &&
                            cell_ref[p][s].position == frame.delivered / 64) begin
                            if (data_slot != -1)
                                return "TX_DUPLICATE_BUFFERED_CELL";
                            data_slot = s;
                        end
                    end
                end
                if (packet.egress[p].valid != (data_slot != -1))
                    return "TX_FIRST_ELIGIBLE";
                beat = packet.egress[p].valid && packet.egress_ready[p];
                final_beat = 0;
                cell_final = 0;
                if (beat) begin
                    final_beat = frame.delivered + 8 >= frame.header.length;
                    cell_final = final_beat || frame.delivered % 64 == 56;
                end
                if (tr.accepted[p] != beat || tr.accepted_final[p] != final_beat)
                    return "TX_ACCEPT_FEEDBACK";
                if (ingress.pool_return[p].present != cell_final || ingress.pool_return[p].done != final_beat)
                    return "TX_RETURN_PRESENCE";
                if (cell_final) begin
                    if (ingress.pool_return[p].cell_id != cell_ref[p][data_slot].address ||
                        ingress.pool_return[p].descriptor != frame.descriptor ||
                        ingress.pool_return[p].qid != frame.stored.qid)
                        return "TX_RETURN_OWNER";
                    retire[p][data_slot] = 1;
                end
            end
            return tr.retired == retire ? "" : "TX_PHYSICAL_RETIRE";
        endfunction

        function string observe(transport_edge_t tr, packet_edge_t packet, edge_t ingress,
                                ingress_e2e_scoreboard packets);
            read_record_t expected_issue;
            slot_mask_t retire;
            string alarm;
            if (!ingress.rst_n)
                clear_epoch();
            if (tr.old_slots != state_view())
                return "TX_OLD_SLOTS";
            if (!packet.active) begin
                if (tr.read_enable || tr.issue.present || tr.capture.present || tr.link.present ||
                    (|tr.captured) || (|tr.reserved) || (|tr.retired) ||
                    (|tr.accepted) || (|tr.accepted_final))
                    return "TX_INACTIVE_ACTION";
                return tr.settled_slots == state_view() ? "" : "TX_INACTIVE_SLOTS";
            end
            expected_issue = next_issue(packets);
            alarm = check_issue(tr, expected_issue);
            if (alarm != "")
                return alarm;
            alarm = check_capture(tr, packets);
            if (alarm != "")
                return alarm;
            alarm = check_presentation(tr, packet, ingress, packets, retire);
            if (alarm != "")
                return alarm;
            if (tr.read_enable && ingress.ram_write.present &&
                tr.read_address == ingress.ram_write.address)
                return "RAM_SAME_ADDRESS";
            foreach (slots[p,s]) begin
                if (tr.reserved[p][s]) begin
                    slots[p][s] = tm_memory_tx_pkg::OUTSTANDING;
                    cell_ref[p][s] = tr.issue;
                end
                if (tr.captured[p][s])
                    slots[p][s] = tm_memory_tx_pkg::BUFFERED;
                if (retire[p][s]) begin
                    slots[p][s] = tm_memory_tx_pkg::FREE;
                    cell_ref[p][s] = '0;
                end
            end
            if (tr.settled_slots != state_view())
                return "TX_SETTLED_SLOTS";
            if (tr.issue.present) begin
                cursor = (int'(tr.issue.port) + 1) % ports;
                read_count[tr.issue.descriptor]++;
                issued++;
            end
            captured += int'(tr.capture.present);
            retired += $countones(retire);
            due[1] = due[0];
            due[0] = tr.issue;
            for (int p = 0; p < ports; p++)
                if (ingress.installed_owner[p].present) begin
                    int unsigned d;
                    d = ingress.installed_owner[p].descriptor;
                    read_count[d] = 0;
                    assigned_count[d] = 0;
                end
            if (ingress.ram_write.present) begin
                int unsigned d, position;
                d = ingress.write_grant.descriptor;
                position = ingress.write_grant.position;
                if (d >= DESCS || position >= MAX_PACKET_CELLS || int'(position) != assigned_count[d])
                    return "TX_WRITE_ASSOCIATION";
                assigned_address[d][position] = int'(ingress.ram_write.address);
                assigned_count[d]++;
            end
            return "";
        endfunction
    endclass

    class ingress_transport_checker extends ingress_packet_checker;
        virtual ingress_transport_if transport;
        ingress_transport_reference transport_model;
        virtual ingress_trace_if trace;
        int observed_file, replay_file;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            int latency;
            string observed_path, replay_path;
            super.build_phase(phase);
            if (!uvm_config_db #(virtual ingress_transport_if)::get(this, "", "transport", transport) ||
                !uvm_config_db #(virtual ingress_trace_if)::get(this, "", "signals", trace) ||
                !uvm_config_db #(int)::get(this, "", "latency", latency) || !(latency inside {1, 2}))
                `uvm_fatal("TRANSPORT_PINS", "Set the physical TX observation interface and latency")
            transport_model = new(int'(reference.ports), latency);
            if (!$value$plusargs("tx_record=%s", observed_path))
                `uvm_fatal("TX_TRACE", "A physical TX trace path is required")
            observed_file = $fopen(observed_path, "w");
            if (observed_file == 0)
                `uvm_fatal("TX_TRACE", "Unable to open the physical TX trace")
            if ($value$plusargs("tx_replay=%s", replay_path)) begin
                replay_file = $fopen(replay_path, "r");
                if (replay_file == 0)
                    `uvm_fatal("TX_REPLAY", "Unable to open the cold replay reference")
            end
        endfunction

        virtual function void write(ingress_packet_observation item);
            string alarm, line;
            logic [$bits(transport_edge_t) + $bits(packet_edge_t) - 1:0] actual, wanted;
            actual = {transport.pins, item.sampled};
            $fdisplay(observed_file, "%h", actual);
            if (replay_file != 0 && ($fgets(line, replay_file) == 0 ||
                $sscanf(line, "%h", wanted) != 1 || actual !== wanted))
                `uvm_fatal("TX_REPLAY", $sformatf("Cold replay differs at edge %0d", trace.pins.pre_edge))
            alarm = transport_model.observe(transport.pins, item.sampled, trace.pins, reference);
            if (alarm != "")
                `uvm_fatal(alarm, $sformatf("Physical TX violation on edge %0d", trace.pins.pre_edge))
            super.write(item);
        endfunction

        function void verify(bit expect_tx = 1);
            string extra;
            bit observed_transfer;
            $fclose(observed_file);
            if (replay_file != 0) begin
                if ($fgets(extra, replay_file) != 0)
                    `uvm_fatal("TX_REPLAY", "Cold replay has unconsumed physical observations")
                $fclose(replay_file);
                `uvm_info("TM20_TX_REPLAY_EXACT", "Physical packet and transport observations match", UVM_NONE)
            end
            observed_transfer = transport_model.issued != 0 || transport_model.captured != 0 ||
                                transport_model.retired != 0;
            if (transport_model.state_view() != '0 ||
                (expect_tx && (transport_model.issued == 0 || transport_model.captured == 0 ||
                               transport_model.retired == 0)) || (!expect_tx && observed_transfer))
                `uvm_fatal("TRANSPORT_DRAIN", "TX slot observations violate the required traffic and drain")
        endfunction
    endclass
