package memory_tx_model_pkg;
    localparam int MAX_PORTS = 4;
    localparam int SLOT_COUNT = 6;
    localparam int CELL_BYTES = 64;
    localparam int BEAT_BYTES = 8;

    typedef logic [511:0] cell_data_t;
    typedef logic [9:0] cell_id_t;
    typedef logic [7:0] desc_id_t;

    typedef struct packed {
        logic [1:0] ingress_id, egress_id, traffic_class;
        logic [15:0] length, tag_value;
        logic [1:0] original_ecn;
        logic mark_request;
    } metadata_t;

    typedef struct packed {
        logic present;
        desc_id_t desc;
        cell_id_t first_cell;
        logic [4:0] cells;
        metadata_t metadata;
    } binding_t;

    typedef struct packed {
        logic present;
        cell_id_t address;
        cell_data_t data;
        desc_id_t desc;
        logic [4:0] position;
        logic append;
        cell_id_t predecessor;
    } write_t;

    typedef struct packed {
        logic present;
        logic [1:0] egress_id;
        logic [2:0] slot;
        desc_id_t desc;
        cell_id_t address;
        logic [4:0] position;
        logic lookup;
        cell_id_t next_cell;
    } issue_t;

    typedef struct packed {
        logic present;
        logic [1:0] egress_id;
        logic [2:0] slot;
        cell_data_t data;
    } capture_t;

    typedef struct packed {
        logic valid;
        logic [63:0] data;
        logic [7:0] keep;
        logic last;
        metadata_t metadata;
    } offer_t;

    typedef struct packed {
        logic cell_return, desc_return;
        cell_id_t address;
        desc_id_t desc;
        logic [3:0] qid;
    } return_t;

    typedef struct packed {
        logic beat, frame_final;
    } accept_t;

    typedef struct packed {
        logic present;
        cell_id_t address, result;
    } lookup_t;

    typedef struct packed {
        logic reset_n, initialized, running, finish;
        logic [MAX_PORTS-1:0] ready;
        binding_t [MAX_PORTS-1:0] binding, active_owner, next_owner;
        logic [MAX_PORTS-1:0][7:0] remaining;
    } caller_t;

    typedef struct packed {
        write_t write_cell;
        cell_data_t raw_read_data;
        lookup_t abort_lookup;
        return_t cleanup;
        issue_t issue;
        capture_t capture;
        logic [1:0] issue_count, capture_count;
        logic [1:0] cursor_before, cursor_after;
    } memory_t;

    typedef struct packed {
        offer_t [MAX_PORTS-1:0] offer;
        accept_t [MAX_PORTS-1:0] accept;
        return_t [MAX_PORTS:0] returns;
        logic [MAX_PORTS:0][1:0] return_count;
        binding_t [MAX_PORTS-1:0] active_after, next_after;
        logic [MAX_PORTS-1:0][7:0] remaining_after;
    } stream_t;

    typedef struct packed {
        caller_t caller;
        memory_t memory;
        stream_t stream;
    } tx_edge_t;

    typedef enum logic [1:0] {FREE, OUTSTANDING, BUFFERED} slot_state_t;

    typedef struct packed {
        slot_state_t state;
        desc_id_t desc;
        cell_id_t address;
        logic [4:0] position;
        cell_data_t data;
    } slot_t;

    typedef struct packed {
        logic live;
        logic linked;
        cell_id_t next_cell;
        desc_id_t desc;
        logic [4:0] position;
    } cell_owner_t;

    typedef struct packed {
        binding_t binding;
        int accepted_beats, issued_cells;
        cell_id_t next_read;
    } frame_t;

    typedef struct packed {
        issue_t route;
        cell_data_t image;
    } due_t;

    typedef struct packed {
        issue_t issue;
        capture_t capture;
        logic [SLOT_COUNT-1:0] legal_slots;
        logic [MAX_PORTS-1:0] requesters;
        offer_t [MAX_PORTS-1:0] offer;
        accept_t [MAX_PORTS-1:0] accept;
        return_t [MAX_PORTS:0] returns;
        logic [MAX_PORTS-1:0][2:0] retire_slot;
        logic [1:0] cursor;
    } expectation_t;

    // Inputs and observations are values sampled by the bench. This class
    // never reads driver state or drives the observation boundary.
    class memory_tx_model;
        const int ports, cells, descriptors, max_length, latency;
        cell_data_t image[0:1023];
        cell_owner_t cell_owner[0:1023];
        int written[0:255];
        cell_id_t write_head[0:255], write_tail[0:255];
        frame_t ordered[MAX_PORTS][2];
        slot_t slots[MAX_PORTS][SLOT_COUNT];
        due_t due[2];
        offer_t held[MAX_PORTS];
        int cursor, waiting[MAX_PORTS];
        int unsigned bound_frames, completed_frames, committed_cells, retired_cells;
        int unsigned expected_bytes, delivered_bytes, issues, captures, cleaned_cells;
        int unsigned epoch;

        function new(int profile, int latency);
            ports = profile == 0 ? 4 : 2;
            cells = profile == 0 ? 1024 : 16;
            descriptors = profile == 0 ? 256 : 8;
            max_length = profile == 0 ? 1536 : 192;
            this.latency = latency;
            epoch = 0;
            clear_control();
        endfunction

        function void clear_control();
            foreach (cell_owner[address]) cell_owner[address] = '0;
            foreach (written[id]) written[id] = 0;
            foreach (ordered[port_id, role]) ordered[port_id][role] = '0;
            foreach (slots[port_id, slot]) slots[port_id][slot] = '0;
            foreach (due[index]) due[index] = '0;
            foreach (held[port_id]) begin
                held[port_id] = '0;
                waiting[port_id] = 0;
            end
            cursor = 0;
            bound_frames = 0;
            completed_frames = 0;
            committed_cells = 0;
            retired_cells = 0;
            expected_bytes = 0;
            delivered_bytes = 0;
            issues = 0;
            captures = 0;
            cleaned_cells = 0;
        endfunction

        function void reset_asserted();
            epoch++;
            clear_control();
        endfunction

        function automatic int frame_beats(binding_t binding);
            return (int'(binding.metadata.length) + BEAT_BYTES - 1) / BEAT_BYTES;
        endfunction

        function automatic int remaining(int port_id);
            if (!ordered[port_id][0].binding.present) return 0;
            return frame_beats(ordered[port_id][0].binding) - ordered[port_id][0].accepted_beats;
        endfunction

        function automatic logic [SLOT_COUNT-1:0] free_slots(int port_id);
            logic [SLOT_COUNT-1:0] mask;
            for (int slot = 0; slot < SLOT_COUNT; slot++)
                mask[slot] = slots[port_id][slot].state == FREE;
            return mask;
        endfunction

        function automatic int unread_role(int port_id);
            for (int role = 0; role < 2; role++) begin
                if (ordered[port_id][role].binding.present &&
                    ordered[port_id][role].issued_cells <
                    int'(ordered[port_id][role].binding.cells)) return role;
            end
            return -1;
        endfunction

        function automatic int serialization_slot(int port_id);
            frame_t frame;
            frame = ordered[port_id][0];
            if (!frame.binding.present) return -1;
            for (int slot = 0; slot < SLOT_COUNT; slot++) begin
                if (slots[port_id][slot].state == BUFFERED &&
                    slots[port_id][slot].desc == frame.binding.desc &&
                    int'(slots[port_id][slot].position) == frame.accepted_beats / 8) return slot;
            end
            return -1;
        endfunction

        function automatic offer_t next_offer(int port_id, int slot);
            offer_t result;
            frame_t frame;
            int byte_offset, valid_bytes;
            frame = ordered[port_id][0];
            byte_offset = frame.accepted_beats * BEAT_BYTES;
            valid_bytes = int'(frame.binding.metadata.length) - byte_offset;
            result = '0;
            result.valid = 1;
            result.metadata = frame.binding.metadata;
            result.last = valid_bytes <= BEAT_BYTES;
            if (valid_bytes > BEAT_BYTES) valid_bytes = BEAT_BYTES;
            for (int lane = 0; lane < valid_bytes; lane++) begin
                result.keep[lane] = 1;
                result.data[8*lane +: 8] =
                    slots[port_id][slot].data[8*(byte_offset % CELL_BYTES + lane) +: 8];
            end
            return result;
        endfunction

        function automatic expectation_t predict(tx_edge_t sample);
            expectation_t expected;
            frame_t frame;
            int port_id, role, slot;
            expected = '0;
            expected.cursor = 2'(cursor);
            if (!(sample.caller.reset_n && sample.caller.initialized && sample.caller.running))
                return expected;

            for (int offset = 0; offset < ports; offset++) begin
                port_id = (cursor + offset) % ports;
                role = unread_role(port_id);
                if (role < 0 || free_slots(port_id) == 0) continue;
                expected.requesters[port_id] = 1;
                if (expected.issue.present) continue;
                frame = ordered[port_id][role];
                expected.issue.present = 1;
                expected.issue.egress_id = 2'(port_id);
                expected.issue.desc = frame.binding.desc;
                expected.issue.address = frame.next_read;
                expected.issue.position = 5'(frame.issued_cells);
                expected.issue.lookup = frame.issued_cells + 1 < int'(frame.binding.cells);
                if (expected.issue.lookup)
                    expected.issue.next_cell = cell_owner[frame.next_read].next_cell;
                expected.legal_slots = free_slots(port_id);
                expected.cursor = 2'((port_id + 1) % ports);
            end

            if (due[latency-1].route.present) begin
                expected.capture.present = 1;
                expected.capture.egress_id = due[latency-1].route.egress_id;
                expected.capture.slot = due[latency-1].route.slot;
                expected.capture.data = due[latency-1].image;
            end

            for (port_id = 0; port_id < ports; port_id++) begin
                slot = serialization_slot(port_id);
                if (slot < 0) continue;
                frame = ordered[port_id][0];
                expected.offer[port_id] = next_offer(port_id, slot);
                if (!sample.caller.ready[port_id]) continue;
                expected.accept[port_id].beat = 1;
                expected.accept[port_id].frame_final = expected.offer[port_id].last;
                if (frame.accepted_beats % 8 != 7 && !expected.offer[port_id].last) continue;
                expected.retire_slot[port_id] = 3'(slot);
                expected.returns[port_id].cell_return = 1;
                expected.returns[port_id].desc_return = expected.offer[port_id].last;
                expected.returns[port_id].address = slots[port_id][slot].address;
                expected.returns[port_id].desc = frame.binding.desc;
                expected.returns[port_id].qid = {2'(port_id), frame.binding.metadata.traffic_class};
            end
            expected.returns[ports] = sample.memory.cleanup;
            return expected;
        endfunction

        // Called only after an entire pre-edge batch has compared. Use the
        // checked issue route for the calendar and the issue-time image for bytes.
        function void advance_reads(tx_edge_t sample, expectation_t expected);
            issue_t issue;
            capture_t capture;
            int port_id, role;
            issue = sample.memory.issue;
            capture = sample.memory.capture;
            if (capture.present) begin
                slots[capture.egress_id][capture.slot].state = BUFFERED;
                slots[capture.egress_id][capture.slot].data = expected.capture.data;
                captures++;
            end
            due[1] = latency == 2 ? due[0] : '0;
            due[0] = '0;
            if (issue.present) begin
                port_id = int'(issue.egress_id);
                role = unread_role(port_id);
                slots[port_id][issue.slot] =
                    '{OUTSTANDING, issue.desc, issue.address, issue.position, '0};
                due[0] = '{issue, image[expected.issue.address]};
                ordered[port_id][role].issued_cells++;
                if (expected.issue.lookup)
                    ordered[port_id][role].next_read = expected.issue.next_cell;
                issues++;
            end
            cursor = int'(expected.cursor);
            for (port_id = 0; port_id < ports; port_id++) begin
                if (!expected.requesters[port_id] ||
                    (issue.present && int'(issue.egress_id) == port_id)) waiting[port_id] = 0;
                else waiting[port_id]++;
            end
        endfunction

        function void advance_stream(tx_edge_t sample, expectation_t expected);
            binding_t binding;
            return_t retired;
            int role;
            for (int port_id = 0; port_id < ports; port_id++) begin
                held[port_id] = '0;
                if (expected.offer[port_id].valid && !sample.caller.ready[port_id])
                    held[port_id] = sample.stream.offer[port_id];
                if (expected.accept[port_id].beat) begin
                    ordered[port_id][0].accepted_beats++;
                    delivered_bytes += $countones(expected.offer[port_id].keep);
                end
                retired = expected.returns[port_id];
                if (retired.cell_return) begin
                    slots[port_id][expected.retire_slot[port_id]] = '0;
                    cell_owner[retired.address] = '0;
                    retired_cells++;
                end
                if (retired.desc_return) begin
                    written[retired.desc] = 0;
                    ordered[port_id][0] = ordered[port_id][1];
                    ordered[port_id][1] = '0;
                    completed_frames++;
                end
                binding = sample.caller.binding[port_id];
                if (binding.present) begin
                    role = ordered[port_id][0].binding.present ? 1 : 0;
                    ordered[port_id][role] = '{binding, 0, 0, binding.first_cell};
                    bound_frames++;
                    expected_bytes += int'(binding.metadata.length);
                end
            end
        endfunction

        function void advance_storage(memory_t memory);
            write_t committed;
            committed = memory.write_cell;
            if (memory.cleanup.cell_return) begin
                cell_owner[memory.cleanup.address] = '0;
                cleaned_cells++;
            end
            if (memory.cleanup.desc_return) written[memory.cleanup.desc] = 0;
            if (!committed.present) return;
            image[committed.address] = committed.data;
            cell_owner[committed.address] = '{1, 0, '0, committed.desc, committed.position};
            if (committed.append) begin
                cell_owner[committed.predecessor].linked = 1;
                cell_owner[committed.predecessor].next_cell = committed.address;
            end else begin
                write_head[committed.desc] = committed.address;
            end
            write_tail[committed.desc] = committed.address;
            written[committed.desc]++;
            committed_cells++;
        endfunction

        function bit drained();
            if (bound_frames != completed_frames || expected_bytes != delivered_bytes ||
                committed_cells != retired_cells + cleaned_cells || issues != captures)
                return 0;
            foreach (cell_owner[address]) if (cell_owner[address].live) return 0;
            foreach (written[id]) if (written[id] != 0) return 0;
            foreach (ordered[port_id, role]) if (ordered[port_id][role].binding.present) return 0;
            foreach (slots[port_id, slot]) if (slots[port_id][slot].state != FREE) return 0;
            foreach (due[index]) if (due[index].route.present) return 0;
            return 1;
        endfunction
    endclass
endpackage
