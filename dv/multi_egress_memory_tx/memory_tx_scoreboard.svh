typedef enum int {CALLER, MEMORY, STREAM} sample_channel_t;

typedef struct packed {
    sample_channel_t channel;
    int edge_id;
    tx_edge_t pins;
    upstream_observation_t upstream;
    physical_slots_t slots;
    physical_memory_t memory_pins;
    physical_frames_t frame_pins;
    pool_pins_t pool_pins;
} observation_t;

class memory_tx_scoreboard extends uvm_subscriber #(observation_t);
    memory_tx_model model;
    tx_edge_t batch;
    physical_slots_t physical_slots;
    physical_memory_t physical_memory;
    physical_frames_t physical_frames;
    pool_pins_t pool_pins;
    bit production;
    int stage;
    int commits_file;
    int unsigned checked_slot_edges;
    write_t allocated_write;
    bit [2:0] sealed_channels;
    int current_edge;
    int active_edges;
    int output_file;
    int replay_file;
    bit finished;
    bit fault_enabled = 1;
    bit selector[8];
    bit prior_issue;
    bit full_slots_seen, full_exchange_seen, local_exchange_seen, two_pending_seen;
    bit link_overlap_seen, early_reuse_seen, idle_rotation_seen, cleanup_lane_seen;
    bit idle_gap_held, cursor_wrap_seen, requester_hole_seen, return_hole_seen, intermediate_seen;
    int unsigned canceled_frames, canceled_cells, canceled_bytes, canceled_responses;
    bit [MAX_PORTS-1:0] saw_seventeen, saw_sixteen, saw_fifteen;
    bit [MAX_PORTS-1:0] bound_and_retired;
    bit [8:0] pending_reset_phases;
    bit [8:0] reset_bins[2];
    binding_t [MAX_PORTS-1:0] reset_owners;
    cell_data_t reset_first_words[MAX_PORTS];
    bit binding_edge, issue_edge, capture_edge, promotion_edge;
    bit completion_qualified, orphan_qualified;
    bit [2:0] transport_qualified;
    bit [MAX_PORTS-1:0] prior_stall;
    bit keep_bins[8][2][2];
    bit return_bins[MAX_PORTS][4][MAX_PORTS];
    bit present_bins[4][2];
    bit credit_bins[3][2][2];
    bit response_bins[5];
    bit [MAX_PORTS-1:0] promoted;
    bit [MAX_PORTS-1:0] retired_cell;
    bit [MAX_PORTS-1:0] accepted;

    `include "memory_tx_write_oracle.svh"
    `include "memory_tx_pool_checks.svh"
    `include "memory_tx_service_checks.svh"

    function new(string name, uvm_component parent);
        super.new(name, parent);
        random_coverage = new();
    endfunction

    function automatic void require(bit pass, string detector);
        if (!pass) `uvm_fatal(detector, $sformatf("Edge %0d", current_edge))
    endfunction

    function automatic bit qualify_rtl_fault(string detector);
        string required_detector;
        if ($value$plusargs("TX_PLANT_DETECTOR=%s", required_detector) &&
            detector == required_detector) begin
            $display("MEMORY_TX_RTL_MUTATION_PASS detector=%s edge=%0d", detector, current_edge);
            $finish;
            return 1;
        end
        return 0;
    endfunction

    function void reset_assertion();
        int remaining, slot;
        if (!(model.drained())) begin
            canceled_frames += model.bound_frames - model.completed_frames;
            canceled_cells += model.committed_cells - model.retired_cells - model.cleaned_cells;
            canceled_bytes += model.expected_bytes - model.delivered_bytes;
            canceled_responses += model.issues - model.captures;
        end
        idle_gap_held = 0;
        pending_reset_phases = '0;
        pending_reset_phases[0] = binding_edge;
        pending_reset_phases[1] = issue_edge;
        pending_reset_phases[2] = model.due[model.latency-1].route.present ||
                                  model.due[0].route.present;
        pending_reset_phases[3] = capture_edge;
        pending_reset_phases[8] = promotion_edge;
        for (int port_id = 0; port_id < model.ports; port_id++) begin
            reset_owners[port_id] = model.ordered[port_id][0].binding;
            reset_first_words[port_id] = model.image[reset_owners[port_id].first_cell];
            if (!reset_owners[port_id].present) continue;
            remaining = model.remaining(port_id);
            slot = model.serialization_slot(port_id);
            pending_reset_phases[4] |= model.free_slots(port_id) == 0;
            pending_reset_phases[5] |= slot >= 0 && model.ordered[port_id][0].accepted_beats % 8 != 0;
            pending_reset_phases[6] |= model.held[port_id].valid && remaining > 1 &&
                                      model.ordered[port_id][0].accepted_beats % 8 == 7;
            pending_reset_phases[7] |= model.held[port_id].valid && remaining == 1;
        end
        reset_producer();
        if (stage == 3) reset_pool();
        model.reset_asserted();
        prior_issue = 0;
        prior_stall = '0;
        promoted = '0;
        accepted = '0;
        retired_cell = '0;
    endfunction

    function automatic string channel_check(observation_t sample, int expected_edge,
                                             bit [2:0] present);
        if (sample.edge_id != expected_edge) return "MIXED_CYCLE";
        if (present[sample.channel]) return "DUPLICATE_SAMPLE";
        return "";
    endfunction

    virtual function void write(observation_t sample);
        string detector;
        detector = channel_check(sample, current_edge, sealed_channels);
        require(detector == "", detector);
        case (sample.channel)
            CALLER: begin
                batch.caller = sample.pins.caller;
                allocated_write = sample.pins.memory.write_cell;
                upstream.arrivals = sample.upstream.arrivals;
                upstream.service_staged = sample.upstream.service_staged;
                upstream.publication = sample.upstream.publication;
                upstream.valid_bytes = sample.upstream.valid_bytes;
                upstream.planted = sample.upstream.planted;
            end
            MEMORY: begin
                batch.memory = sample.pins.memory;
                upstream.ram_write = sample.upstream.ram_write;
                physical_slots = sample.slots;
                physical_memory = sample.memory_pins;
                physical_frames = sample.frame_pins;
                pool_pins = sample.pool_pins;
            end
            STREAM: batch.stream = sample.pins.stream;
        endcase
        sealed_channels[sample.channel] = 1;
    endfunction

    `include "memory_tx_commit_checks.svh"

    function automatic bit is_bound(desc_id_t id);
        foreach (model.ordered[port_id, role]) begin
            if (model.ordered[port_id][role].binding.present &&
                model.ordered[port_id][role].binding.desc == id) return 1;
        end
        return 0;
    endfunction

    function automatic string check_caller(tx_edge_t sample);
        binding_t incoming;
        write_t incoming_cell;
        lookup_t abort_lookup;
        return_t cleanup;
        bit [255:0] same_edge_bindings;
        same_edge_bindings = '0;
        for (int port_id = 0; port_id < MAX_PORTS; port_id++) begin
            if (sample.caller.active_owner[port_id] !== model.ordered[port_id][0].binding ||
                sample.caller.next_owner[port_id] !== model.ordered[port_id][1].binding ||
                int'(sample.caller.remaining[port_id]) != model.remaining(port_id))
                return "PRE_EDGE_OWNER";
            incoming = sample.caller.binding[port_id];
            if (!incoming.present) continue;
            if (int'(incoming.desc) >= model.descriptors || port_id >= model.ports ||
                int'(incoming.metadata.egress_id) != port_id ||
                int'(incoming.metadata.ingress_id) >= model.ports ||
                int'(incoming.metadata.length) < 60 ||
                int'(incoming.metadata.length) > model.max_length ||
                int'(incoming.cells) != (int'(incoming.metadata.length) + 63) / 64 ||
                int'(incoming.cells) != model.written[incoming.desc] ||
                incoming.first_cell != model.write_head[incoming.desc] ||
                is_bound(incoming.desc) || same_edge_bindings[incoming.desc] ||
                model.ordered[port_id][1].binding.present || model.remaining(port_id) > 16)
                return "BINDING";
            same_edge_bindings[incoming.desc] = 1;
        end

        incoming_cell = sample.memory.write_cell;
        if (incoming_cell.present) begin
            if (int'(incoming_cell.address) >= model.cells ||
                int'(incoming_cell.desc) >= model.descriptors ||
                model.cell_owner[incoming_cell.address].live || is_bound(incoming_cell.desc) ||
                same_edge_bindings[incoming_cell.desc] ||
                int'(incoming_cell.position) != model.written[incoming_cell.desc] ||
                incoming_cell.append != (incoming_cell.position != 0))
                return "WRITE_LIFETIME";
            if (incoming_cell.append &&
                (incoming_cell.predecessor != model.write_tail[incoming_cell.desc] ||
                 !model.cell_owner[incoming_cell.predecessor].live))
                return "WRITE_LINK";
        end
        abort_lookup = sample.memory.abort_lookup;
        if (abort_lookup.present &&
            (!model.cell_owner[abort_lookup.address].live ||
             !model.cell_owner[abort_lookup.address].linked ||
             is_bound(model.cell_owner[abort_lookup.address].desc) ||
             abort_lookup.result != model.cell_owner[abort_lookup.address].next_cell))
            return "ABORT_LOOKUP";
        cleanup = sample.memory.cleanup;
        if ((cleanup.cell_return || cleanup.desc_return) &&
            (int'(cleanup.desc) >= model.descriptors || is_bound(cleanup.desc) ||
             same_edge_bindings[cleanup.desc] || model.written[cleanup.desc] == 0 ||
             (cleanup.cell_return && (!model.cell_owner[cleanup.address].live ||
              model.cell_owner[cleanup.address].desc != cleanup.desc))))
            return "CLEANUP_CALLER";
        return "";
    endfunction

    function automatic string check_read(tx_edge_t sample, expectation_t expected);
        issue_t issue;
        capture_t capture;
        issue = sample.memory.issue;
        capture = sample.memory.capture;
        if (sample.memory.issue_count > 1) return "DUPLICATE_ISSUE";
        if (sample.memory.issue_count != 2'(issue.present)) return "ISSUE_SAMPLE";
        if (sample.memory.cursor_before != 2'(model.cursor)) return "CURSOR_BEFORE";
        if (issue.present && !expected.requesters[issue.egress_id]) return "ISSUE_CREDIT";
        if (issue.present != expected.issue.present ||
            (issue.present && issue.egress_id != expected.issue.egress_id)) return "MEM-08";
        if (sample.memory.cursor_after != expected.cursor) return "CURSOR_AFTER";
        if (issue.present) begin
            if (issue.desc != expected.issue.desc || issue.address != expected.issue.address ||
                issue.position != expected.issue.position) return "READ_ADDRESS";
            if (!model.cell_owner[expected.issue.address].live ||
                model.cell_owner[expected.issue.address].desc != expected.issue.desc)
                return "READ_LIFETIME";
            if (issue.slot >= 6 || !expected.legal_slots[issue.slot]) return "ISSUE_SLOT";
            if (issue.lookup != expected.issue.lookup ||
                (issue.lookup && (!model.cell_owner[expected.issue.address].linked ||
                 issue.next_cell != expected.issue.next_cell))) return "TX_LINK";
        end
        if (sample.memory.capture_count > 1) return "DUPLICATE_CAPTURE";
        if (sample.memory.capture_count != 2'(capture.present)) return "CAPTURE_SAMPLE";
        if (capture.present != expected.capture.present) return "CAPTURE_EDGE";
        if (capture.present) begin
            if (capture.egress_id != expected.capture.egress_id ||
                capture.slot != expected.capture.slot) return "CAPTURE_ROUTE";
            if (sample.memory.raw_read_data !== expected.capture.data) return "RAM_DATA";
            if (capture.data !== sample.memory.raw_read_data) return "CAPTURE_DATA";
        end
        return "";
    endfunction

    function automatic string check_stream(tx_edge_t sample, expectation_t expected);
        offer_t actual, wanted;
        for (int port_id = 0; port_id < MAX_PORTS; port_id++) begin
            actual = sample.stream.offer[port_id];
            wanted = expected.offer[port_id];
            if (actual.valid != wanted.valid) return "MEM-09";
            if (actual.valid) begin
                if (model.held[port_id].valid && actual !== model.held[port_id])
                    return "HELD_OFFER";
                if (actual.keep !== wanted.keep) return "KEEP";
                if (actual.last !== wanted.last) return "LAST";
                if (actual.metadata !== wanted.metadata) return "METADATA";
                for (int lane = 0; lane < 8; lane++) begin
                    if (wanted.keep[lane] &&
                        actual.data[8*lane +: 8] !== wanted.data[8*lane +: 8]) return "BYTE";
                end
            end
            if (sample.stream.accept[port_id] !== expected.accept[port_id]) return "FEEDBACK";
            if (expected.requesters[port_id] && model.waiting[port_id] == model.ports - 1 &&
                (!sample.memory.issue.present || int'(sample.memory.issue.egress_id) != port_id))
                return "SERVICE_BOUND";
        end
        for (int lane = 0; lane <= MAX_PORTS; lane++) begin
            if (sample.stream.return_count[lane] > 1) return "DUPLICATE_RETURN";
            if (sample.stream.return_count[lane] !=
                2'(sample.stream.returns[lane].cell_return || sample.stream.returns[lane].desc_return))
                return "RETURN_SAMPLE";
            if ((expected.returns[lane].cell_return || expected.returns[lane].desc_return ||
                 sample.stream.return_count[lane] != 0) &&
                sample.stream.returns[lane] !== expected.returns[lane]) return "RETURN";
        end
        return "";
    endfunction

    function automatic string compare(tx_edge_t sample, expectation_t expected);
        string detector;
        if (!sample.caller.reset_n || !sample.caller.initialized || !sample.caller.running) begin
            if (sample.memory.issue_count != 0 || sample.memory.capture_count != 0 ||
                sample.memory.issue.present || sample.memory.capture.present ||
                sample.memory.write_cell.present || sample.caller.binding != '0 ||
                sample.stream.offer != '0 || sample.stream.accept != '0 ||
                sample.stream.return_count != '0)
                return "RESET_GATE";
        end
        detector = check_caller(sample);
        if (detector != "") return detector;
        detector = check_read(sample, expected);
        if (detector != "") return detector;
        return check_stream(sample, expected);
    endfunction

    function automatic void check_settled(tx_edge_t sample, expectation_t expected);
        binding_t active, successor;
        int remaining;
        for (int port_id = 0; port_id < MAX_PORTS; port_id++) begin
            active = model.ordered[port_id][0].binding;
            successor = model.ordered[port_id][1].binding;
            remaining = model.remaining(port_id) - int'(expected.accept[port_id].beat);
            if (expected.accept[port_id].frame_final) begin
                active = successor;
                successor = '0;
                remaining = model.frame_beats(active);
            end
            if (sample.caller.binding[port_id].present) begin
                if (active.present) successor = sample.caller.binding[port_id];
                else begin
                    active = sample.caller.binding[port_id];
                    remaining = model.frame_beats(active);
                end
            end
            require(sample.stream.active_after[port_id] === active &&
                    sample.stream.next_after[port_id] === successor &&
                    int'(sample.stream.remaining_after[port_id]) == remaining,
                    "SETTLED_OWNER");
        end
    endfunction

    function automatic void sample_reset_coverage(tx_edge_t sample);
        binding_t incoming, previous;
        bit reused;
        if (pending_reset_phases == 0) return;
        for (int port_id = 0; port_id < model.ports; port_id++) begin
            incoming = sample.caller.binding[port_id];
            if (!incoming.present) continue;
            reused = 0;
            for (int old_port = 0; old_port < model.ports; old_port++) begin
                previous = reset_owners[old_port];
                if (!previous.present) continue;
                if (incoming.desc == previous.desc &&
                    incoming.metadata.tag_value == previous.metadata.tag_value &&
                    incoming.first_cell == previous.first_cell &&
                    model.image[incoming.first_cell] != reset_first_words[old_port])
                    reused = 1;
            end
            reset_bins[reused] |= pending_reset_phases;
            pending_reset_phases = '0;
            return;
        end
    endfunction

    function automatic void sample_storage_coverage(tx_edge_t sample, expectation_t expected);
        bit capture_here, issue_here, other_issue, retires;
        int outstanding, free_count, remaining;
        if (sample.memory.issue.lookup && sample.memory.abort_lookup.present &&
            sample.memory.write_cell.append)
            link_overlap_seen = 1;
        if (expected.returns[model.ports].cell_return)
            cleanup_lane_seen = 1;
        if (sample.memory.write_cell.present) begin
            foreach (model.ordered[port_id, role]) begin
                if (role != 0 || !model.ordered[port_id][role].binding.present) continue;
                if (model.ordered[port_id][role].accepted_beats >= 8 &&
                    sample.memory.write_cell.address ==
                        model.ordered[port_id][role].binding.first_cell &&
                    sample.memory.write_cell.desc !=
                        model.ordered[port_id][role].binding.desc) early_reuse_seen = 1;
            end
        end
        for (int port_id = 0; port_id < model.ports; port_id++) begin
            capture_here = sample.memory.capture.present &&
                           int'(sample.memory.capture.egress_id) == port_id;
            issue_here = sample.memory.issue.present && int'(sample.memory.issue.egress_id) == port_id;
            other_issue = sample.memory.issue.present && !issue_here;
            retires = expected.returns[port_id].cell_return;
            free_count = $countones(model.free_slots(port_id));
            outstanding = 0;
            for (int slot = 0; slot < SLOT_COUNT; slot++)
                outstanding += int'(model.slots[port_id][slot].state == OUTSTANDING);
            if (free_count == 0) full_slots_seen = 1;
            if (outstanding == 2) two_pending_seen = 1;
            if (free_count == 0 && outstanding == 1 && capture_here && retires &&
                other_issue && sample.memory.write_cell.present) full_exchange_seen = 1;
            if (free_count == 1 && outstanding == 1 && capture_here && retires && issue_here)
                local_exchange_seen = 1;
            remaining = model.remaining(port_id);
            if (remaining == 17) saw_seventeen[port_id] = 1;
            if (sample.caller.binding[port_id].present) begin
                if (remaining == 16) saw_sixteen[port_id] = 1;
                if (remaining == 15) saw_fifteen[port_id] = 1;
                if (expected.accept[port_id].frame_final) bound_and_retired[port_id] = 1;
            end
        end
    endfunction

    function automatic void sample_coverage(tx_edge_t sample, expectation_t expected);
        int simultaneous_returns, credit, kind, earliest_offer;
        int port_id;
        bit retirement, contention, stalled, single_cell;
        offer_t offer;
        sample_storage_coverage(sample, expected);
        sample_reset_coverage(sample);
        selector[{prior_issue, sample.memory.issue.present, sample.memory.capture.present}] = 1;
        simultaneous_returns = 0;
        for (int lane = 0; lane < model.ports; lane++)
            simultaneous_returns += int'(expected.returns[lane].cell_return);
        if (sample.memory.issue.present && int'(sample.memory.issue.egress_id) == model.ports-1)
            cursor_wrap_seen = 1;
        if (idle_gap_held && $countones(expected.requesters) > 1) begin
            idle_rotation_seen = 1;
            idle_gap_held = 0;
        end
        for (int hole = 1; hole < model.ports-1; hole++) begin
            if (expected.requesters[0] && expected.requesters[model.ports-1] &&
                !expected.requesters[hole]) requester_hole_seen = 1;
            if (expected.returns[0].cell_return &&
                expected.returns[model.ports-1].cell_return &&
                !expected.returns[hole].cell_return) return_hole_seen = 1;
        end
        for (port_id = 0; port_id < model.ports; port_id++) begin
            offer = expected.offer[port_id];
            retirement = expected.returns[port_id].cell_return;
            contention = (expected.requesters & ~(4'b0001 << port_id)) != 0;
            if (model.unread_role(port_id) >= 0) begin
                credit = $countones(model.free_slots(port_id));
                if (credit > 2) credit = 2;
                credit_bins[credit][retirement][contention] = 1;
            end
            if (retirement) begin
                if (!offer.last && offer.keep == '1) intermediate_seen = 1;
                return_bins[port_id][offer.metadata.traffic_class][simultaneous_returns-1] = 1;
                if (offer.last) begin
                    stalled = prior_stall[port_id];
                    single_cell = offer.metadata.length <= 64;
                    keep_bins[$countones(offer.keep)-1][stalled][single_cell] = 1;
                end
            end
            if (offer.valid && !prior_stall[port_id]) begin
                if (promoted[port_id]) earliest_offer = 3;
                else if (retired_cell[port_id]) earliest_offer = 2;
                else if (accepted[port_id]) earliest_offer = 1;
                else earliest_offer = 0;
                present_bins[earliest_offer][sample.caller.ready[port_id]] = 1;
            end
            promoted[port_id] = expected.accept[port_id].frame_final &&
                                 model.ordered[port_id][1].binding.present;
            accepted[port_id] = expected.accept[port_id].beat;
            retired_cell[port_id] = retirement;
            prior_stall[port_id] = offer.valid && !sample.caller.ready[port_id];
        end
        if (sample.memory.capture.present) begin
            port_id = int'(sample.memory.capture.egress_id);
            kind = model.due[model.latency-1].route.desc == model.ordered[port_id][0].binding.desc ? 0 : 2;
            kind += int'(expected.accept[port_id].frame_final);
            response_bins[kind] = 1;
        end
        for (port_id = 0; port_id < model.ports; port_id++)
            if (promoted[port_id] && (!sample.memory.capture.present ||
                int'(sample.memory.capture.egress_id) != port_id)) response_bins[4] = 1;
        prior_issue = sample.memory.issue.present;
    endfunction

    function automatic tx_edge_t normalize(tx_edge_t sample);
        if (!sample.memory.capture.present) sample.memory.raw_read_data = '0;
        if (!sample.memory.issue.lookup) sample.memory.issue.next_cell = '0;
        return sample;
    endfunction

    function automatic void trace_edge(tx_edge_t sample);
        tx_edge_t recorded;
        upstream_observation_t recorded_upstream;
        tx_edge_t normalized;
        normalized = normalize(sample);
        if (output_file != 0) $fdisplay(output_file, "%h %h", normalized, upstream);
        if (replay_file != 0)
            require($fscanf(replay_file, "%h %h", recorded, recorded_upstream) == 2 &&
                    normalized === recorded && upstream === recorded_upstream,
                    "SEED_REPLAY");
    endfunction

    `include "memory_tx_faults.svh"

    function automatic string seal_check(int edge_id, bit [2:0] present);
        if (edge_id != current_edge) return "MIXED_CYCLE";
        if (present != '1) return "MISSING_SAMPLE";
        return "";
    endfunction

    function automatic string completion_check(bit marker, bit drained);
        if (!marker) return "MISSING_COMPLETION";
        if (!drained) return "ORPHAN_OWNER";
        return "";
    endfunction

    function automatic void qualify_transport();
        observation_t packet;
        packet = '0;
        packet.channel = CALLER;
        packet.edge_id = current_edge;
        require(channel_check(packet, current_edge, '0) == "", "TRANSPORT_NEIGHBOR");
        require(seal_check(current_edge, '1) == "", "SEAL_NEIGHBOR");
        require(seal_check(current_edge, 3'b101) == "MISSING_SAMPLE", "MISSING_SAMPLE_FAULT");
        require(channel_check(packet, current_edge, 3'b001) == "DUPLICATE_SAMPLE",
                "DUPLICATE_SAMPLE_FAULT");
        packet.edge_id++;
        require(channel_check(packet, current_edge, '0) == "MIXED_CYCLE", "MIXED_CYCLE_FAULT");
        transport_qualified = '1;
    endfunction

    function automatic void seal(int edge_id);
        expectation_t expected;
        string detector;
        detector = seal_check(edge_id, sealed_channels);
        require(detector == "", detector);
        if (!(&transport_qualified)) qualify_transport();
        batch.memory.write_cell = allocated_write;
        expected = model.predict(batch);
        detector = stage == 3 ? check_pool(expected) : "";
        if (detector == "") detector = check_write_pins();
        if (detector == "") detector = compare(batch, expected);
        if (detector == "") detector = check_producer();
        if (production) begin
            if (detector == "") detector = check_commits(expected);
            if (detector == "" && stage >= 2) detector = check_frame_commits(expected);
            record_commits(detector != "");
        end
        if (upstream.planted != NO_FAULT) begin
            require(upstream.planted == expected_write_fault, "UNREQUESTED_WRITE_MUTATION");
            case (expected_write_fault)
                WRITE_BYTE_FAULT: require(detector == "RAM_WRITE_BYTE", "WRITE_MUTATION_VERDICT");
                WRITE_ADDRESS_FAULT:
                    require(detector == "RAM_WRITE_ADDRESS", "WRITE_MUTATION_VERDICT");
                LIVE_CELL_FAULT: require(detector == "WRITE_LIFETIME", "WRITE_MUTATION_VERDICT");
                default: require(0, "WRITE_MUTATION_CONFIG");
            endcase
            trace_edge(batch);
            $display("MEMORY_TX_WRITE_MUTATION_PASS %s %s edge=%0d",
                     expected_write_fault.name(), detector, current_edge);
            $finish;
            return;
        end
        if (detector != "") begin
            if (output_file != 0) $fdisplay(output_file, "%h %h", normalize(batch), upstream);
            if (qualify_rtl_fault(detector)) return;
            if (production) begin
                $display("TX_REPRO edge=%0d violation=%s reset_n=%0b run=%0b ready=%b publication=%h write=%h",
                         current_edge, detector, batch.caller.reset_n, batch.caller.running,
                         batch.caller.ready, upstream.publication, allocated_write);
                $display("TX_REPRO issue wanted=%h observed=%h capture wanted=%h observed=%h",
                         expected.issue, batch.memory.issue, expected.capture, batch.memory.capture);
                for (int lane = 0; lane < model.ports; lane++)
                    $display("TX_REPRO lane=%0d offer wanted=%h observed=%h return wanted=%h observed=%h",
                             lane, expected.offer[lane], batch.stream.offer[lane],
                             expected.returns[lane], batch.stream.returns[lane]);
            end
            `uvm_fatal(detector, $sformatf(
                "Edge %0d issue expected=%p observed=%p capture expected=%p observed=%p",
                current_edge, expected.issue, batch.memory.issue, expected.capture, batch.memory.capture))
        end
        check_settled(batch, expected);
        if (fault_enabled) qualify_faults(batch, expected);
        if (!orphan_qualified && !model.drained()) begin
            require(completion_check(1, model.drained()) == "ORPHAN_OWNER", "ORPHAN_OWNER_FAULT");
            orphan_qualified = 1;
        end
        binding_edge = |batch.caller.binding;
        issue_edge = batch.memory.issue.present;
        capture_edge = batch.memory.capture.present;
        promotion_edge = 0;
        for (int port_id = 0; port_id < model.ports; port_id++) begin
            if (expected.accept[port_id].frame_final &&
                (model.ordered[port_id][1].binding.present ||
                 batch.caller.binding[port_id].present)) promotion_edge = 1;
        end
        if (batch.caller.reset_n && batch.caller.initialized && !batch.caller.running &&
            model.cursor != 0) idle_gap_held = 1;
        if (batch.caller.reset_n && batch.caller.initialized && batch.caller.running) begin
            active_edges++;
            sample_coverage(batch, expected);
        end
        if (workload != DIRECTED)
            random_coverage.observe(batch, upstream, expected, model, reserved_owner,
                                    workload, current_edge);
        measure_service(expected);
        update_producer(expected);
        model.advance_reads(batch, expected);
        model.advance_stream(batch, expected);
        model.advance_storage(batch.memory);
        trace_edge(batch);
        if (batch.caller.finish) begin
            detector = completion_check(1, model.drained());
            require(detector == "", detector);
            require(completion_check(0, model.drained()) == "MISSING_COMPLETION",
                    "MISSING_COMPLETION_FAULT");
            producer_drain();
            completion_qualified = 1;
            finished = 1;
        end
        current_edge++;
        sealed_channels = '0;
        batch = '0;
        upstream = '0;
    endfunction

    function automatic directed_bins_t legacy_bins(output int total);
        directed_bins_t hits;
        hits = '0;
        total = 0;
        foreach (selector[index]) begin
            if (model.latency == 1 && index[2] != index[0]) continue;
            hits[total++] = selector[index];
        end
        foreach (keep_bins[keep, stall, single_cell]) begin
            if (single_cell != 0 && keep < 3) continue;
            hits[total++] = keep_bins[keep][stall][single_cell];
        end
        foreach (return_bins[port_id, traffic_class, count]) begin
            if (port_id >= model.ports || count >= model.ports) continue;
            hits[total++] = return_bins[port_id][traffic_class][count];
        end
        foreach (present_bins[cause, ready]) hits[total++] = present_bins[cause][ready];
        foreach (credit_bins[credit, retire, contention]) begin
            if (model.ports == 2 && credit == 0) continue;
            hits[total++] = credit_bins[credit][retire][contention];
        end
        foreach (response_bins[kind]) begin
            if (kind == 1) continue;
            hits[total++] = response_bins[kind];
        end
        return hits;
    endfunction

    function automatic void finish_directed();
        require(full_slots_seen, "MISSING_FULL_SLOTS");
        require(full_exchange_seen, "MISSING_FULL_EXCHANGE");
        require(local_exchange_seen, "MISSING_LOCAL_EXCHANGE");
        require(model.latency != 2 || two_pending_seen, "MISSING_TWO_OUTSTANDING");
        require(link_overlap_seen && early_reuse_seen && cleanup_lane_seen, "MISSING_LINK_WITNESS");
        require(idle_rotation_seen && cursor_wrap_seen, "MISSING_IDLE_CURSOR");
        require(model.ports == 2 || (requester_hole_seen && return_hole_seen), "MISSING_HOLES");
        require(intermediate_seen, "MISSING_INTERMEDIATE_KEEP");
        $display("MEMORY_TX_RESET_CANCELED frames=%0d cells=%0d bytes=%0d due=%0d",
                 canceled_frames, canceled_cells, canceled_bytes, canceled_responses);
        $display("MEMORY_TX_RESET_REUSE_BINS %b %b", reset_bins[0], reset_bins[1]);
        require((&reset_bins[0]) && (&reset_bins[1]), "RESET_REUSE_COVERAGE");
        require(orphan_qualified && completion_qualified && (&transport_qualified),
                "MISSING_SHUTDOWN_OR_TRANSPORT_FAULT");
        require((|saw_seventeen) && (|saw_sixteen) && (|bound_and_retired),
                "MISSING_HANDOFF_WITNESS");
    endfunction
endclass
