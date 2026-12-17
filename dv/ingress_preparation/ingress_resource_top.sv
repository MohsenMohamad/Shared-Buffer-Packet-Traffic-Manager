module ingress_resource_top;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;
    import ingress_live_fixture_pkg::*;
    import ingress_oracle_pkg::*;

    ingress_live_fixture endpoint;
    ingress_oracle reference;
    policy_t policy;
    ingress_t [PORTS-1:0] offered;
    edge_t observed;
    int sampled_trace;
    string cleanup_fault, return_fault;
    int return_overlap;
    longint unsigned simultaneous_return_edge;
    bit armed_return_fault;
    bit detected_return_fault;
    bit detected_cleanup_fault;
    bit saw_capture_exchange, saw_capture_decline;
    bit saw_status_full_exchange, saw_double_status_completion;
    bit [1:0] small_depth, small_insert, small_pop;

    task automatic edge_sample(bit rst_n, bit assertion, bit run, bit [PORTS-1:0] retire_ready);
        string alarm;
        observed = endpoint.advance(rst_n, assertion, run, policy, offered, retire_ready);
        if (cleanup_fault != "" && observed.pre_edge == 23 && observed.cleanup_lookup.present) begin
            if (cleanup_fault == "link")
                observed.cleanup_lookup.successor ^= 1;
            else
                observed.cleanup.cell_id ^= 1;
        end
        if (armed_return_fault) begin
            if (observed.pre_edge != simultaneous_return_edge || !observed.cleanup.has_cell ||
                !observed.cleanup.done)
                $fatal(1, "Return mutation did not reach its registered edge");
            for (int p = 0; p < endpoint.ports; p++)
                if (!observed.pool_return[p].has_cell || !observed.pool_return[p].done)
                    $fatal(1, "Return mutation needs all clean lower-lane events");
            case (return_fault)
                "missing": observed.pool_return[0] = '0;
                "duplicate": observed.pool_return[1] = observed.pool_return[0];
                default: $fatal(1, "Unknown simultaneous return fault");
            endcase
        end
        if (sampled_trace != 0)
            $fdisplay(sampled_trace, "%h", observed);
        if (!detected_cleanup_fault && !detected_return_fault) begin
            alarm = reference.observe(observed);
            if (alarm != "" && armed_return_fault) begin
                if (observed.pre_edge != simultaneous_return_edge ||
                    alarm != (return_fault == "missing" ? "SETTLED_POOL" : "RETURN_OWNER"))
                    $fatal(1, "Unexpected simultaneous return detector %s at %0d", alarm, observed.pre_edge);
                detected_return_fault = 1;
                $display("TM18_RESOURCE_DETECTOR %s edge=%0d", alarm, observed.pre_edge);
            end else if (alarm != "") begin
                if (observed.pre_edge != 23 || !observed.cleanup_lookup.present ||
                    (cleanup_fault == "link" ? alarm != "CLEANUP_LINK" :
                     cleanup_fault == "owner" ? alarm != "CLEANUP_ACTION" : 1))
                    $fatal(1, "Component witness rejected %s at edge %0d", alarm, observed.pre_edge);
                detected_cleanup_fault = 1;
                $display("TM18_RESOURCE_DETECTOR %s edge=%0d", alarm, observed.pre_edge);
            end
        end
        if (observed.old.capture_depth[0] == 2 && observed.pop[0] && observed.offered[0].valid) begin
            saw_capture_exchange |= observed.capture[0] && observed.ready[0];
            saw_capture_decline |= !observed.capture[0] && !observed.ready[0];
        end
        if (observed.old.status_depth[0] inside {4, 5}) begin
            int index = int'(observed.old.status_depth[0])-4;
            small_depth[index] = 1;
            small_insert[index] |= observed.status_insert[0];
            small_pop[index] |= observed.status_pop[0];
        end
        if (observed.old.status_depth[0] == 8) begin
            saw_status_full_exchange |= observed.status_pop[0] && observed.status_insert[0];
            saw_double_status_completion |= $countones(observed.status_ready_write[0]) == 2;
        end
    endtask

    function automatic ingress_t packet_word(int length, int beat, int egress, int traffic_class);
        ingress_t word;
        word = '0;
        word.valid = 1;
        word.metadata = '{16'(length), 8'(egress), 8'(traffic_class), 16'h1978, 2'b01};
        for (int b = 0; b < 8; b++) begin
            word.beat.data[b*8+:8] = 8'(b + 23 * beat + 11 * traffic_class);
            word.beat.keep[b] = 8 * beat + b < length;
        end
        word.beat.last = 8 * (beat + 1) >= length;
        return word;
    endfunction

    task automatic send(int ingress_port, int length, int first, int egress, int traffic_class);
        for (int b = first; b < (length + 7) / 8; b++) begin
            offered[ingress_port] = packet_word(length, b, egress, traffic_class);
            for (int retry = 0; retry < 64; retry++) begin
                edge_sample(1, 0, 1, '0);
                if (observed.capture[ingress_port])
                    break;
            end
            if (!observed.capture[ingress_port])
                $fatal(1, "Source did not progress in the directed witness");
        end
        offered[ingress_port] = '0;
    endtask

    task automatic drain();
        for (int i = 0; i < 2048; i++) begin
            edge_sample(1, 0, 1, '1);
            if (endpoint.idle()) begin
                if (!detected_cleanup_fault && !detected_return_fault && reference.finish() != "")
                    $fatal(1, "Witness left live ownership");
                return;
            end
        end
        $fatal(1, "Witness did not reach drain");
    endtask

    task automatic dynamic_floor(bit scarcity);
        send(0, 192, 0, 0, 1);
        send(0, 192, 0, 1, 1);
        if (scarcity)
            send(0, 60, 0, 1, 2);
        repeat (4)
            edge_sample(1, 0, 1, '0);
        offered[0] = packet_word(65, 0, 0, 0);
        edge_sample(1, 0, 1, '0);
        if (!observed.capture[0])
            $fatal(1, "Target header was not captured");
        offered[0] = '0;
        // A return at this decision edge must be too late for admission.
        edge_sample(1, 0, 1, scarcity ? 4'b0001 : '0);
        if (observed.old.pool.unreserved != (scarcity ? 9 : 10) ||
            observed.old.pool.held[0] != 0 || observed.old.pool.free_desc == 0 ||
            !observed.decision[0].present || observed.decision[0].demand != 2)
            $fatal(1, "Dynamic policy preconditions not reached");
        if (scarcity) begin
            if (observed.decision[0].result != 1 || observed.decision[0].reason != QUEUE_LIMIT ||
                observed.reserve[0].present || !observed.pool_return[0].has_cell)
                $fatal(1, "Expected one temporary queue-limit rejection on returned credit");
        end else if (!observed.reserve[0].present || observed.reserve[0].cells != 2)
            $fatal(1, "Expected the post-reservation floor to permit the two-cell grant");
        send(0, 65, 1, 0, 0);
        drain();
    endtask

    task automatic scarce_prefix(bit only_descriptor);
        int early_port, later_port;
        disposition_code_t reason;
        if (only_descriptor) begin
            repeat (7)
                send(0, 60, 0, 0, 0);
            early_port = 1;
            later_port = 0;
            reason = NO_DESCRIPTOR;
        end else begin
            repeat (42)
                send(0, 1536, 0, 0, 0);
            send(0, 960, 0, 0, 0);
            early_port = 1;
            later_port = 2;
            reason = NO_CELLS;
        end
        repeat (4)
            edge_sample(1, 0, 1, '0);
        offered[early_port] = packet_word(only_descriptor ? 60 : 65, 0, 0, 0);
        offered[later_port] = packet_word(60, 0, 0, 0);
        edge_sample(1, 0, 1, '0);
        offered = '0;
        if (!observed.capture[early_port] || !observed.capture[later_port])
            $fatal(1, "Both prefix contenders must capture");
        edge_sample(1, 0, 1, 4'b0001);
        if (observed.old.admit_cursor != 1 || !observed.decision[0].present ||
            !observed.decision[1].present || observed.decision[0].ingress_port != early_port ||
            observed.decision[1].ingress_port != later_port || !observed.pool_return[0].has_cell)
            $fatal(1, "Prefix contention preconditions not reached");
        if (only_descriptor) begin
            if (observed.old.pool.free_desc != 1 || !observed.reserve[0].present ||
                observed.reserve[1].present || observed.decision[1].reason != reason ||
                !observed.pool_return[0].done ||
                observed.reserve[0].descriptor == observed.pool_return[0].descriptor)
                $fatal(1, "The prefix must consume one old descriptor and reject the later header");
        end else begin
            if (observed.old.pool.unreserved != 1 || observed.reserve[0].present ||
                observed.decision[0].reason != reason || !observed.reserve[1].present ||
                observed.reserve[1].cells != 1)
                $fatal(1, "The early two-cell reject must leave one old credit available");
        end
        send(early_port, only_descriptor ? 60 : 65, 1, 0, 0);
        send(later_port, 60, 1, 0, 0);
        drain();
    endtask

    task automatic capture_choice(bit exchange_allowed);
        endpoint.allow_full_capture_exchange = exchange_allowed;
        for (int b = 0; b <= 16; b++) begin
            offered[0] = packet_word(192, b, 0, 0);
            if (b == 16)
                offered[0].beat.last = 1;
            edge_sample(1, 0, 1, '0);
            if (!observed.capture[0])
                $fatal(1, "Old 192-byte source did not reach the early tail");
        end
        offered[0] = '0;
        // Two written cells retain the old context while the next
        // packet fills its capture FIFO. Its held third beat witnesses
        // the first mandatory old pop at full occupancy.
        send(0, 60, 0, 0, 0);
        drain();
        if ((exchange_allowed && !saw_capture_exchange) || (!exchange_allowed && !saw_capture_decline))
            $fatal(1, "Requested full capture choice did not occur");
    endtask

    task automatic status_capacity();
        int ports = endpoint.ports;
        send(0, 60, 0, 0, 0);
        drain();
        // Retain writer priority 1. All live sources close two consecutive
        // cells, leaving port zero's old status unready for younger rejects.
        for (int b = 0; b < 9; b++) begin
            for (int p = 0; p < ports; p++)
                offered[p] = packet_word(65, b, p, 0);
            edge_sample(1, 0, 1, '0);
            if (observed.capture != (ports == 2 ? 4'b0011 : 4'b1111))
                $fatal(1, "Aligned final-write sources did not capture");
        end
        offered = '0;
        // Seven younger statuses fill the ring. The seventh is a legal
        // header with malformed bytes, so its cleanup completion lands
        // with the old packet's publication.
        for (int n = 0; n < 12; n++) begin
            offered[0] = packet_word(60, 0, ports == 4 && n == 6 ? 0 : 255, 0);
            offered[0].beat.keep = '0;
            offered[0].beat.last = 1;
            for (int retry = 0; retry < 16; retry++) begin
                edge_sample(1, 0, 1, '0);
                if (observed.capture[0])
                    break;
            end
            if (!observed.capture[0])
                $fatal(1, "Younger status source did not capture");
        end
        offered = '0;
        drain();
        if (ports == 4 && (!saw_status_full_exchange || !saw_double_status_completion))
            $fatal(1, "Missing full status exchange or the two completion writes");
        if (ports == 2 && (small_depth != '1 || small_insert != '1 || small_pop != '1))
            $fatal(1, "Missing small natural status depth, insertion or ordered pop %b/%b/%b",
                   small_depth, small_insert, small_pop);
    endtask

    task automatic simultaneous_returns(int profile);
        int ports;
        bit [PORTS-1:0] all_ready;
        ports = profile == PRIMARY ? 4 : 2;
        simultaneous_return_edge = profile == PRIMARY ? 52 : 36;
        for (int p = 0; p < ports; p++) begin
            send(0, 60, 0, p, 0);
            all_ready[p] = 1;
        end
        repeat (4)
            edge_sample(1, 0, 1, '0);

        for (int tick = 0; tick <= 10; tick++) begin
            offered = '0;
            if (tick < 8)
                offered[0] = packet_word(192, tick, 0, 1);
            if (tick == 9) begin
                offered[0] = packet_word(192, 8, 0, 1);
                offered[0].beat.last = 1;
            end
            if ((return_overlap & 2) != 0 && tick inside {[1:8]})
                offered[1] = packet_word(60, tick - 1, 0, 2);
            if ((return_overlap & 1) != 0 && tick inside {[2:9]})
                offered[(return_overlap & 2) != 0 ? 2 : 1] = packet_word(60, tick - 2, 1, 2);
            edge_sample(1, 0, 1, '0);
            for (int p = 0; p < ports; p++)
                if (offered[p].valid && !observed.capture[p])
                    $fatal(1, "Simultaneous-return source did not capture at tick %0d", tick);
        end
        if (!observed.abort_mark[0].present || observed.abort_mark[0].assigned_cells != 1)
            $fatal(1, "The one-cell abort was not marked before the return edge");
        offered = '0;
        armed_return_fault = return_fault != "";
        edge_sample(1, 0, 1, all_ready);
        armed_return_fault = 0;
        if (observed.pre_edge != simultaneous_return_edge ||
            !observed.cleanup.has_cell || !observed.cleanup.done ||
            observed.ram_write.present != ((return_overlap & 1) != 0) ||
            observed.publication.present != ((return_overlap & 2) != 0))
            $fatal(1, "Simultaneous return trigger failed for write/publication class %0d", return_overlap);
        if (return_fault == "") begin
            for (int p = 0; p < ports; p++)
                if (!observed.pool_return[p].has_cell || !observed.pool_return[p].done)
                    $fatal(1, "Physical egress %0d did not return its old frame", p);
            $display("TM18_ALL_RETURNS profile=%0d count=%0d edge=%0d overlap=%0d",
                     profile, ports + 1, observed.pre_edge, return_overlap);
        end
        drain();
    endtask

    initial begin
        string witness, trace;
        int profile, capacity;
        if (!$value$plusargs("witness=%s", witness) ||
            !(witness inside {"dynamic_fit", "dynamic_scarce", "last_descriptor", "last_cell",
                              "capture_exchange", "capture_decline", "status_capacity", "all_returns"}))
            $fatal(1, "Expected a directed resource witness");
        void'($value$plusargs("cleanup_fault=%s", cleanup_fault));
        void'($value$plusargs("return_fault=%s", return_fault));
        void'($value$plusargs("return_overlap=%d", return_overlap));
        if (return_fault != "" && (witness != "all_returns" ||
            !(return_fault inside {"missing", "duplicate"})))
            $fatal(1, "The return mutation needs the simultaneous-return witness");
        if (cleanup_fault != "" && (witness != "capture_exchange" || !(cleanup_fault inside {"owner", "link"})))
            $fatal(1, "The cleanup mutation needs the two-cell capture exchange");
        if ($value$plusargs("record=%s", trace)) begin
            sampled_trace = $fopen(trace, "w");
            if (sampled_trace == 0)
                $fatal(1, "Cannot capture resource witness");
        end
        profile = witness inside {"last_cell", "status_capacity"} ? PRIMARY : SMALL;
        if (witness inside {"capture_exchange", "capture_decline", "all_returns", "status_capacity"})
            void'($value$plusargs("profile=%d", profile));
        if (return_overlap < 0 || return_overlap > (profile == PRIMARY ? 3 : 2))
            $fatal(1, "Invalid witness overlap configuration");
        capacity = profile == PRIMARY ? 1024 : 16;
        endpoint = new(profile);
        reference = new(profile);
        for (int q = 0; q < (profile == PRIMARY ? 16 : 8); q++) begin
            policy.limit[q] = 11'(capacity);
            policy.threshold[q] = 1;
        end
        edge_sample(0, 1, 0, '0);
        repeat (2)
            edge_sample(0, 0, 0, '0);
        edge_sample(1, 0, 0, '0);
        if (witness inside {"dynamic_fit", "dynamic_scarce"}) begin
            policy.dynamic_policy = 1;
            policy.alpha = '{default:13'd4096};
            policy.alpha[0] = 64;
        end
        edge_sample(1, 0, 1, '0);

        case (witness)
            "capture_exchange", "capture_decline": capture_choice(witness == "capture_exchange");
            "status_capacity": status_capacity();
            "all_returns": simultaneous_returns(profile);
            "dynamic_fit", "dynamic_scarce": dynamic_floor(witness == "dynamic_scarce");
            default: scarce_prefix(witness == "last_descriptor");
        endcase

        if (return_fault != "" && !detected_return_fault)
            $fatal(1, "Simultaneous return mutation did not activate");
        if (cleanup_fault != "" && !detected_cleanup_fault)
            $fatal(1, "Cleanup mutation did not activate at the expected edge");
        if (sampled_trace != 0)
            $fclose(sampled_trace);
        $display("TM18_RESOURCE_PASS witness=%s profile=%0d", witness, profile);
        $finish;
    end
endmodule
