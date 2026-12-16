package ingress_e2e_pkg;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;

    typedef struct packed {
        bit present, granted;
        int unsigned descriptor;
    } ownership_t;

    typedef struct packed {
        bit present;
        int unsigned qid, descriptor;
    } dispatch_t;

    typedef struct packed {
        int unsigned ingress_port, egress_port, traffic_class;
        logic [15:0] length, tag_value;
        logic [1:0] original_ecn;
        bit mark;
    } egress_meta_t;

    typedef struct packed {
        bit valid;
        stream_beat_t beat;
        egress_meta_t metadata;
        // Passive normalization of the selected live binding. No
        // descriptor is added to the hardware packet wires.
        int unsigned descriptor;
    } egress_offer_t;

    typedef struct packed {
        bit active, reset_assertion;
        ingress_t [PORTS-1:0] ingress;
        bit [PORTS-1:0] ingress_ready, egress_ready;
        ownership_t [PORTS-1:0] admission;
        dispatch_t [PORTS-1:0] abort_completion;
        publication_t publication;
        dispatch_t [PORTS-1:0] dispatch;
        publication_t [PORTS-1:0] binding;
        egress_offer_t [PORTS-1:0] egress;
        // Sampled before publication. The separate ingress pool checks
        // validate these credit inputs before composition is qualified.
        logic [QUEUES-1:0][10:0] held;
        policy_t policy;
    } packet_edge_t;

    class captured_packet;
        ingress_metadata_t header;
        int unsigned ingress_port, descriptor, delivered;
        longint unsigned epoch, source_sequence;
        byte unsigned bytes[$];
        bit ended, malformed, published;
        publication_t stored;
    endclass

    class packet_queue;
        captured_packet entries[$];
    endclass

    // This scoreboard owns packet identity, order and bytes. The TX monitor
    // separately owns slot availability, eligible offer timing and credits.
    class ingress_e2e_scoreboard;
        int unsigned ports, descriptor_count, cells, max_length;
        longint unsigned epoch;
        longint unsigned next_sequence[PORTS];
        int unsigned delivered_packets, canceled_descriptors;
        bit [PORTS-1:0] held_offer;
        egress_offer_t [PORTS-1:0] prior_offer;
        captured_packet capturing[PORTS], owned[DESCS];
        packet_queue unadmitted[PORTS], published[QUEUES], bound[PORTS];

        function new(int profile);
            ports = profile == SMALL ? 2 : 4;
            descriptor_count = profile == SMALL ? 8 : 256;
            cells = profile == SMALL ? 16 : 1024;
            max_length = profile == SMALL ? 192 : 1536;
            reset_epoch();
        endfunction

        function void reset_epoch();
            epoch++;
            foreach (owned[d]) begin
                canceled_descriptors += int'(owned[d] != null);
                owned[d] = null;
            end
            foreach (capturing[p]) begin
                capturing[p] = null;
                next_sequence[p] = 0;
                unadmitted[p] = new;
                bound[p] = new;
            end
            foreach (published[q])
                published[q] = new;
            held_offer = '0;
            prior_offer = '0;
        endfunction

        function void capture(int p, ingress_t offered);
            captured_packet frame;
            logic [7:0] valid_bytes;
            int offset;
            frame = capturing[p];
            if (frame == null) begin
                frame = new;
                frame.header = offered.metadata;
                frame.ingress_port = p;
                frame.epoch = epoch;
                frame.source_sequence = next_sequence[p]++;
                unadmitted[p].entries.push_back(frame);
                capturing[p] = frame;
            end
            valid_bytes = '0;
            offset = frame.bytes.size();
            for (int b = 0; b < 8; b++) begin
                valid_bytes[b] = offset + b < int'(frame.header.length);
                if (offered.beat.keep[b] && frame.bytes.size() <= max_length)
                    frame.bytes.push_back(offered.beat.data[8*b +: 8]);
            end
            frame.malformed |= offered.beat.keep != valid_bytes ||
                               offered.beat.last != (offset + 8 >= int'(frame.header.length));
            if (offered.beat.last) begin
                frame.ended = 1;
                capturing[p] = null;
            end
        endfunction

        function int unsigned route(captured_packet frame);
            return CLASS_COUNT * int'(frame.header.destination) + int'(frame.header.traffic_class);
        endfunction

        function string admit(int p, ownership_t event_record);
            captured_packet frame;
            if (!event_record.present)
                return "";
            if (unadmitted[p].entries.size() == 0)
                return "E2E_ADMISSION";
            frame = unadmitted[p].entries.pop_front();
            if (!event_record.granted)
                return "";
            if (event_record.descriptor >= descriptor_count ||
                owned[event_record.descriptor] != null)
                return "E2E_DESCRIPTOR";
            if (int'(frame.header.destination) >= ports ||
                int'(frame.header.traffic_class) >= CLASS_COUNT ||
                int'(frame.header.length) < MIN_FRAME_BYTES || int'(frame.header.length) > max_length)
                return "E2E_HEADER";
            frame.descriptor = event_record.descriptor;
            owned[frame.descriptor] = frame;
            return "";
        endfunction

        function string abort_packet(int p, dispatch_t event_record);
            captured_packet frame;
            if (!event_record.present)
                return "";
            if (event_record.descriptor >= descriptor_count)
                return "E2E_ABORT_OWNER";
            frame = owned[event_record.descriptor];
            if (frame == null || frame.published || frame.ingress_port != p ||
                route(frame) != event_record.qid)
                return "E2E_ABORT_OWNER";
            owned[event_record.descriptor] = null;
            return "";
        endfunction

        function string publish(packet_edge_t sample);
            publication_t record;
            captured_packet frame;
            bit mark;
            record = sample.publication;
            if (!record.present)
                return "";
            if (record.descriptor >= descriptor_count || record.qid >= ports * CLASS_COUNT ||
                record.first_cell >= cells)
                return "E2E_PUBLICATION_OWNER";
            frame = owned[record.descriptor];
            if (frame == null || frame.published || !frame.ended || frame.malformed ||
                frame.bytes.size() != int'(frame.header.length) || route(frame) != record.qid)
                return "E2E_PUBLICATION_OWNER";
            mark = sample.policy.ecn_enable[record.qid] &&
                   sample.held[record.qid] >= sample.policy.threshold[record.qid] &&
                   (frame.header.original_ecn inside {2'b01, 2'b10});
            if (record.ingress_port != frame.ingress_port || record.length != frame.header.length ||
                record.tag_value != frame.header.tag_value || record.original_ecn != frame.header.original_ecn ||
                record.cells != ((frame.bytes.size() + 63) / 64) || record.mark != mark)
                return "E2E_PUBLICATION_META";
            frame.published = 1;
            frame.stored = record;
            published[record.qid].entries.push_back(frame);
            return "";
        endfunction

        function string bind_packet(int p, dispatch_t popped, publication_t binding);
            captured_packet frame;
            if (popped.present != binding.present)
                return "E2E_BIND_PAIR";
            if (!binding.present)
                return "";
            if (binding.qid >= ports * CLASS_COUNT || binding.qid / CLASS_COUNT != p ||
                popped.qid != binding.qid || popped.descriptor != binding.descriptor)
                return "E2E_BIND_ROUTE";
            if (published[binding.qid].entries.size() == 0)
                return "E2E_QUEUE_ORDER";
            frame = published[binding.qid].entries[0];
            if (frame.descriptor != binding.descriptor)
                return "E2E_QUEUE_ORDER";
            if (binding != frame.stored)
                return "E2E_BIND_META";
            frame = published[binding.qid].entries.pop_front();
            bound[p].entries.push_back(frame);
            return "";
        endfunction

        function string accept_egress(int p, egress_offer_t sample, bit ready);
            captured_packet frame;
            egress_meta_t wanted;
            logic [7:0] keep;
            int left;
            if (held_offer[p] && sample != prior_offer[p])
                return "E2E_HOLD";
            held_offer[p] = sample.valid && !ready;
            prior_offer[p] = sample;
            if (!sample.valid)
                return "";
            if (bound[p].entries.size() == 0)
                return "E2E_UNBOUND";
            frame = bound[p].entries[0];
            if (sample.metadata.egress_port != p)
                return "E2E_DESTINATION";
            if (sample.descriptor != frame.descriptor)
                return "E2E_BIND_ORDER";
            wanted = '{frame.ingress_port, p, int'(frame.header.traffic_class), frame.header.length,
                       frame.header.tag_value, frame.header.original_ecn, frame.stored.mark};
            if (sample.metadata != wanted)
                return "E2E_METADATA";
            left = frame.bytes.size() - int'(frame.delivered);
            keep = '0;
            for (int b = 0; b < 8; b++)
                keep[b] = b < left;
            if (sample.beat.keep != keep || sample.beat.last != (left <= 8))
                return "E2E_FRAME_BOUNDARY";
            for (int b = 0; b < 8 && b < left; b++)
                if (sample.beat.data[8*b +: 8] != frame.bytes[frame.delivered + b])
                    return "E2E_BYTES";
            if (ready) begin
                if (left <= 8) begin
                    frame = bound[p].entries.pop_front();
                    owned[frame.descriptor] = null;
                    delivered_packets++;
                end else
                    frame.delivered += 8;
            end
            return "";
        endfunction

        function string observe(packet_edge_t sample);
            string problem;
            if (!sample.active || sample.reset_assertion) begin
                if (sample.reset_assertion)
                    reset_epoch();
                for (int p = 0; p < PORTS; p++)
                    if (sample.ingress_ready[p] || sample.egress[p].valid || sample.admission[p].present ||
                        sample.abort_completion[p].present || sample.dispatch[p].present ||
                        sample.binding[p].present)
                        return "E2E_RESET";
                return sample.publication.present ? "E2E_RESET" : "";
            end
            // Check pre-edge descriptor availability and old queue/binding
            // heads. Neither returns nor a new publication can bypass them.
            for (int p = 0; p < ports; p++) begin
                problem = admit(p, sample.admission[p]);
                if (problem != "")
                    return problem;
            end
            for (int p = 0; p < ports; p++) begin
                problem = accept_egress(p, sample.egress[p], sample.egress_ready[p]);
                if (problem != "")
                    return problem;
                problem = bind_packet(p, sample.dispatch[p], sample.binding[p]);
                if (problem != "")
                    return problem;
                problem = abort_packet(p, sample.abort_completion[p]);
                if (problem != "")
                    return problem;
            end
            problem = publish(sample);
            if (problem != "")
                return problem;
            for (int p = 0; p < ports; p++)
                if (sample.ingress_ready[p] && sample.ingress[p].valid)
                    capture(p, sample.ingress[p]);
            for (int p = int'(ports); p < PORTS; p++)
                if (sample.ingress_ready[p] || sample.admission[p].present || sample.egress[p].valid ||
                    sample.dispatch[p].present || sample.binding[p].present || sample.abort_completion[p].present)
                    return "E2E_INACTIVE_LANE";
            return "";
        endfunction

        function string finish();
            foreach (owned[d])
                if (owned[d] != null)
                    return "E2E_NONEMPTY";
            foreach (capturing[p])
                if (capturing[p] != null || unadmitted[p].entries.size() != 0 ||
                    bound[p].entries.size() != 0 || held_offer[p])
                    return "E2E_NONEMPTY";
            foreach (published[q])
                if (published[q].entries.size() != 0)
                    return "E2E_NONEMPTY";
            return "";
        endfunction
    endclass
endpackage
