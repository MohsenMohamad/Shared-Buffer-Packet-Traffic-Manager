module ingress_storage_top;
    timeunit 1ns;
    timeprecision 1ps;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;

    typedef struct packed {
        bit enabled;
        int port, descriptor, cell_index, slot, address;
    } read_route_t;

    typedef struct packed {
        bit active, reset_asserted;
        ingress_t input_beat;
        bit input_capture;
        write_t write_pin;
        append_t append_pin;
        publication_t published, binding;
        read_route_t issue, capture_route;
        lookup_t tx_lookup;
        logic [511:0] read_data, prefetch_write_data;
        ingress_metadata_t output_meta;
        stream_beat_t output_beat;
        bit output_valid, output_ready;
        bit [5:0] old_slots, settled_slots;
        return_t [PORTS-1:0] releases;
    } storage_sample_t;

    `include "ingress_payload_responder.svh"

    class storage_fixture;
        int latency, port, sent, captured;
        ingress_payload_responder payload_port;
        byte unsigned ingress_bytes[$];
        logic [511:0] prefetch[6];
        bit [5:0] allocated;
        bit [1:0] loaded;
        read_route_t pending[2];
        int addresses[2] = '{11, 4};
        int slots[2] = '{5, 2};

        function new(int latency, int port);
            this.latency = latency;
            this.port = port;
            payload_port = new(latency);
        endfunction

        function storage_sample_t step(int phase, ingress_t offered, bit output_ready, bit reset_now);
            storage_sample_t pins;
            read_route_t due_route;
            logic [511:0] due_word;
            int cell_index;
            pins = '0;
            pins.active = phase >= 0 && !reset_now;
            pins.reset_asserted = reset_now;
            due_route = pending[latency-1];
            due_word = payload_port.advance();
            pending[1] = pending[0];
            pending[0] = '0;
            pins.read_data = due_word;
            pins.old_slots = allocated;
            if (!pins.active) begin
                if (reset_now) begin
                    // The memory pipeline is external and retains its bus
                    // deliveries while the TX routing reservations are reset.
                    foreach (pending[i])
                        pending[i] = '0;
                    ingress_bytes.delete();
                    loaded = '0;
                    allocated = '0;
                    sent = 0;
                    captured = 0;
                end
                pins.settled_slots = allocated;
                return pins;
            end
            pins.input_beat = offered;
            pins.output_ready = output_ready;
            if (loaded[sent / 8] && sent < 9) begin
                cell_index = sent / 8;
                pins.output_valid = 1;
                pins.output_meta = '{16'd65, 8'(port), 8'd1, 16'h1a1a, 2'b10};
                pins.output_beat.data = prefetch[slots[cell_index]][(sent%8)*64 +: 64];
                pins.output_beat.keep = sent == 8 ? 8'h01 : 8'hff;
                pins.output_beat.last = sent == 8;
                if (output_ready) begin
                    if (sent inside {7, 8}) begin
                        pins.releases[port] = '{1, 1, sent == 8, addresses[cell_index],
                                                3, port * CLASS_COUNT + 1, 0};
                        allocated[slots[cell_index]] = 0;
                    end
                    sent++;
                end
            end
            if (offered.valid) begin
                pins.input_capture = 1;
                for (int b = 0; b < 8; b++)
                    if (offered.beat.keep[b])
                        ingress_bytes.push_back(offered.beat.data[b*8 +: 8]);
            end
            // Directed downstream boundary: these are independent RAM
            // preload commands. The earlier observed ingress beats define
            // data only. They do not imply a registered ingress service
            // or eligible ingress write at these phases.
            if (phase inside {8, 9}) begin
                cell_index = phase - 8;
                pins.write_pin.present = 1;
                pins.write_pin.address = addresses[cell_index];
                for (int b = 0; b < 64 && cell_index * 64 + b < ingress_bytes.size(); b++)
                    pins.write_pin.data[b*8 +: 8] = ingress_bytes[cell_index * 64 + b];
                if (cell_index == 1)
                    pins.append_pin = '{1, addresses[0], addresses[1]};
            end
            if (phase == 10)
                pins.published = '{1, port, 3, port * CLASS_COUNT + 1, addresses[0],
                                   2, 16'd65, 16'h1a1a, 2'b10, 0};
            if (phase == 11)
                pins.binding = '{1, port, 3, port * CLASS_COUNT + 1, addresses[0],
                                 2, 16'd65, 16'h1a1a, 2'b10, 0};
            if (phase inside {12, 13}) begin
                cell_index = phase - 12;
                pins.issue = '{1, port, 3, cell_index, slots[cell_index], addresses[cell_index]};
                if (cell_index == 0)
                    pins.tx_lookup = payload_port.lookup(1, addresses[0]);
                pending[0] = pins.issue;
                allocated[pins.issue.slot] = 1;
            end
            payload_port.commit(pins.write_pin, pins.append_pin, pins.issue.enabled, pins.issue.address);
            if (due_route.enabled) begin
                pins.capture_route = due_route;
                pins.prefetch_write_data = pins.read_data;
                prefetch[due_route.slot] = pins.read_data;
                loaded[due_route.cell_index] = 1;
                captured++;
            end
            pins.settled_slots = allocated;
            return pins;
        endfunction
    endclass

    class storage_monitor;
        int latency, port, cell_capacity, written, issued, delivered;
        int physical[2];
        int buffered_slot[2];
        ingress_metadata_t metadata;
        byte unsigned payload[$];
        read_route_t pending[2];
        bit [5:0] claimed;
        bit [1:0] buffered;
        bit published, bound, held_output;
        stream_beat_t previous_offer;
        int checked_bind, checked_capture, checked_hold, checked_return, checked_reset, checked_link;

        function new(int latency, int port, int cell_capacity);
            this.latency = latency;
            this.port = port;
            this.cell_capacity = cell_capacity;
        endfunction

        function string observe(storage_sample_t pins);
            read_route_t due;
            int cell_index;
            bit expected_offer, accepted;
            if (!pins.active) begin
                if (pins.write_pin.present || pins.issue.enabled || pins.capture_route.enabled ||
                    pins.output_valid || pins.releases != '0 || pins.settled_slots != '0)
                    return "STORAGE_RESET";
                if (pins.reset_asserted) begin
                    written = 0;
                    issued = 0;
                    delivered = 0;
                    payload.delete();
                    claimed = '0;
                    buffered = '0;
                    pending = '{default:'0};
                    bound = 0;
                    published = 0;
                    held_output = 0;
                    checked_reset++;
                end
                return "";
            end
            if (pins.old_slots != claimed)
                return "STORAGE_SLOT";
            due = pending[latency-1];
            if (pins.capture_route.enabled != due.enabled ||
                (due.enabled && pins.capture_route != due))
                return "STORAGE_DUE_ROUTE";
            if (due.enabled) begin
                if (!claimed[due.slot])
                    return "STORAGE_SLOT";
                for (int b = 0; b < 64 && due.cell_index * 64 + b < payload.size(); b++)
                    if (pins.read_data[b*8 +: 8] != payload[due.cell_index * 64 + b] ||
                        pins.prefetch_write_data[b*8 +: 8] != payload[due.cell_index * 64 + b])
                        return "STORAGE_RESPONSE_BYTES";
                checked_capture++;
            end
            if (pins.issue.enabled != (bound && issued < 2))
                return "STORAGE_ISSUE";
            if (pins.issue.enabled) begin
                if (pins.issue.port != port || pins.issue.descriptor != 3 ||
                    pins.issue.cell_index != issued || pins.issue.address != physical[issued] ||
                    pins.issue.slot < 0 || pins.issue.slot >= 6 || claimed[pins.issue.slot])
                    return "STORAGE_ISSUE_ROUTE";
                if (issued == 0) begin
                    if (!pins.tx_lookup.present || pins.tx_lookup.address != physical[0] ||
                        pins.tx_lookup.successor != physical[1])
                        return "STORAGE_LINK";
                    checked_link++;
                end else if (pins.tx_lookup.present)
                    return "STORAGE_LINK";
                if (pins.write_pin.present && pins.issue.address == pins.write_pin.address)
                    return "STORAGE_COLLISION";
                claimed[pins.issue.slot] = 1;
                issued++;
            end else if (pins.tx_lookup.present)
                return "STORAGE_LINK";
            pending[1] = pending[0];
            pending[0] = pins.issue;
            cell_index = delivered / 8;
            expected_offer = delivered < 9 && bound && buffered[cell_index];
            if (pins.output_valid != expected_offer)
                return "STORAGE_OFFER";
            if (held_output && (!pins.output_valid || pins.output_beat != previous_offer))
                return "STORAGE_HOLD";
            held_output = pins.output_valid && !pins.output_ready;
            if (held_output)
                checked_hold++;
            previous_offer = pins.output_beat;
            accepted = pins.output_valid && pins.output_ready;
            if (expected_offer) begin
                if (pins.output_meta != metadata || pins.output_beat.last != (delivered == 8) ||
                    pins.output_beat.keep != (delivered == 8 ? 8'h01 : 8'hff))
                    return "STORAGE_METADATA";
                for (int b = 0; b < 8 && 8 * delivered + b < payload.size(); b++)
                    if (pins.output_beat.data[b*8 +: 8] != payload[8 * delivered + b])
                        return "STORAGE_OUTPUT_BYTES";
            end
            for (int p = 0; p < PORTS; p++) begin
                if (p == port && accepted && (delivered inside {7, 8})) begin
                    if (pins.releases[p] != return_t'{1, 1, delivered == 8, physical[cell_index],
                                               3, port * CLASS_COUNT + 1, 0})
                        return "STORAGE_RETURN";
                    claimed[buffered_slot[cell_index]] = 0;
                    buffered[cell_index] = 0;
                    checked_return++;
                end else if (pins.releases[p] != '0)
                    return "STORAGE_RETURN";
            end
            if (accepted)
                delivered++;
            if (due.enabled) begin
                buffered[due.cell_index] = 1;
                buffered_slot[due.cell_index] = due.slot;
            end

            if (pins.settled_slots != claimed)
                return "STORAGE_SLOT";
            if (pins.binding.present) begin
                if (!published || bound || pins.binding.first_cell != physical[0] ||
                    pins.binding.descriptor != 3 || pins.binding.ingress_port != port)
                    return "STORAGE_BIND";
                bound = 1;
                checked_bind++;
            end
            if (pins.published.present) begin
                if (written != 2 || published || pins.published.first_cell != physical[0] ||
                    pins.published.descriptor != 3 || pins.published.length != metadata.length ||
                    pins.published.tag_value != metadata.tag_value || pins.published.cells != 2)
                    return "STORAGE_PUBLICATION";
                published = 1;
            end
            if (pins.write_pin.present) begin
                if (written > 1 || pins.write_pin.address >= cell_capacity ||
                    payload.size() <= written * 64 ||
                    (written == 1 && (pins.write_pin.address == physical[0] ||
                       !pins.append_pin.present || pins.append_pin.predecessor != physical[0] ||
                       pins.append_pin.successor != pins.write_pin.address)))
                    return "STORAGE_WRITE";
                physical[written] = pins.write_pin.address;
                for (int b = 0; b < 64 && written * 64 + b < payload.size(); b++)
                    if (pins.write_pin.data[b*8 +: 8] != payload[written * 64 + b])
                        return "STORAGE_WRITE_BYTES";
                written++;
            end
            if (pins.input_capture) begin
                if (payload.size() == 0)
                    metadata = pins.input_beat.metadata;
                for (int b = 0; b < 8; b++)
                    if (pins.input_beat.beat.keep[b])
                        payload.push_back(pins.input_beat.beat.data[b*8 +: 8]);
            end
            return "";
        endfunction

        function bit complete();
            return delivered == 9 && claimed == '0 && buffered == '0 && checked_bind == 2 && checked_capture == 2 &&
                   checked_hold >= 2 && checked_return == 2 && checked_link == 2 && checked_reset == 2;
        endfunction
    endclass

    bit clock, negative_test;
    storage_sample_t wire_values;
    storage_monitor passive_monitor;
    string first_alarm;
    int observed_edge, first_alarm_edge;

    assert property (@(posedge clock) disable iff (!wire_values.active || negative_test)
        wire_values.output_valid && !wire_values.output_ready |=>
        wire_values.output_valid && $stable(wire_values.output_beat) && $stable(wire_values.output_meta));

    always @(posedge clock) begin
        string alarm;
        if (first_alarm == "") begin
            alarm = passive_monitor.observe(wire_values);
            if (alarm != "") begin
                first_alarm = alarm;
                first_alarm_edge = observed_edge;
            end
        end
        observed_edge++;
    end

    task sample(storage_sample_t pins);
        wire_values = pins;
        #1ns clock = 1;
        #1ns clock = 0;
    endtask

    function automatic ingress_t stimulus(int phase, int port, bit fresh);
        ingress_t value;
        value = '0;
        if (phase < 0 || phase > 8)
            return value;
        value.valid = 1;
        value.metadata = '{16'd65, 8'(port), 8'd1, 16'h1a1a, 2'b10};
        value.beat.last = phase == 8;
        value.beat.keep = phase == 8 ? 8'h01 : 8'hff;
        for (int b = 0; b < 8; b++)
            value.beat.data[b*8 +: 8] = 8'(phase * 8 + b) ^ (fresh ? 8'h9c : 8'h31);
        return value;
    endfunction

    initial begin
        int profile, latency, port, expected_edge;
        string fault, wanted;
        storage_fixture endpoint;
        storage_sample_t pins;
        profile = PRIMARY;
        latency = 1;
        fault = "";
        void'($value$plusargs("profile=%d", profile));
        void'($value$plusargs("latency=%d", latency));
        void'($value$plusargs("storage_fault=%s", fault));
        negative_test = fault != "";
        if (!(profile inside {PRIMARY, SMALL}) || !(latency inside {1, 2}))
            $fatal(1, "Invalid storage configuration");
        port = profile == SMALL ? 1 : 3;
        endpoint = new(latency, port);
        passive_monitor = new(latency, port, profile == SMALL ? 16 : 1024);
        sample(endpoint.step(-1, '0, 0, 1));
        repeat (4)
            sample(endpoint.step(-1, '0, 0, 0));
        for (int t = 0; t <= 12; t++)
            sample(endpoint.step(t, stimulus(t, port, 0), 0, 0));
        pins = endpoint.step(-1, '0, 0, 1);
        if (fault == "stale_capture") begin
            pins.capture_route.enabled = 1;
            wanted = "STORAGE_RESET";
            expected_edge = 18;
        end
        sample(pins);
        repeat (4)
            sample(endpoint.step(-1, '0, 0, 0));
        for (int t = 0; t < 32; t++) begin
            pins = endpoint.step(t, stimulus(t, port, 1),
                                 !(t inside {[13+latency:14+latency], [23+latency:24+latency]}), 0);
            if (fault == "wrong_slot" && t == 12 + latency) begin
                pins.capture_route.slot = 1;
                wanted = "STORAGE_DUE_ROUTE";
                expected_edge = 23 + t;
            end
            if (fault == "missing_final" && pins.output_valid && pins.output_beat.last && wanted == "") begin
                pins.output_valid = 0;
                wanted = "STORAGE_OFFER";
                expected_edge = 23 + t;
            end
            sample(pins);
        end
        if (fault == "") begin
            if (first_alarm != "" || !passive_monitor.complete())
                $fatal(1, "Storage fixture failed at edge %0d: %s", first_alarm_edge, first_alarm);
            $display("TM18_STORAGE_BINS profile=%0d latency=%0d bind=%0d response=%0d hold=%0d returns=%0d reset=%0d link=%0d",
                     profile, latency, passive_monitor.checked_bind, passive_monitor.checked_capture,
                     passive_monitor.checked_hold, passive_monitor.checked_return,
                     passive_monitor.checked_reset, passive_monitor.checked_link);
        end else begin
            if (first_alarm != wanted || first_alarm_edge != expected_edge || wanted == "")
                $fatal(1, "Storage detector mismatch. Expected %s at %0d, observed %s at %0d",
                       wanted, expected_edge, first_alarm, first_alarm_edge);
            $display("TM18_STORAGE_DETECTOR %s edge=%0d", first_alarm, first_alarm_edge);
        end
        $display("TM18_STORAGE_PASS");
        $finish;
    end
endmodule
