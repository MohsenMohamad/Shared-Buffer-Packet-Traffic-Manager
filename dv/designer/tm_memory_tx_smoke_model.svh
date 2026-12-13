class memory_tx_model;
    typedef struct packed {
        queue_binding_t owner;
        int unsigned requested, delivered;
        cell_id_t next_address;
    } frame_t;
    typedef struct packed {
        slot_state_t state;
        tx_cell_t cell_ref;
        cell_payload_t bytes;
    } slot_t;
    typedef struct packed {
        bit present;
        tx_id_t lane;
        data_slot_t slot;
        cell_payload_t bytes;
    } response_t;

    frame_t frames[N_TX][$];
    slot_t slots[N_TX][DATA_SLOTS];
    response_t pipe[MEM_RD_LATENCY];
    cell_payload_t contents[N_CELL];
    cell_id_t successors[N_CELL];
    bit valid_cell[N_CELL], valid_link[N_CELL];
    int cursor;
    int edge_id;
    int delivered[N_TX], service_beats[N_TX], idle_no_binding[N_TX], idle_capture[N_TX];
    int service_edges, random_edges;
    int holds_full, holds_partial, first_stall, immediate_cell, same_bank, simultaneous_lookup;
    int all_full, isolated_stall, concurrent_returns, promotions, bubbles, restart_pending;
    bit [7:0] keep_seen;
    bit completed_length[1:MAX_FRAME_BYTES];
    bit address_zero, address_high;
    bit previous_cell[N_TX];

    function void check(bit condition, string detector);
        if (!condition)
            `uvm_fatal(detector, $sformatf("Memory/TX mismatch on edge %0d", edge_id))
    endfunction

    function void reset_state();
        foreach (pipe[stage])
            if (pipe[stage].present)
                restart_pending++;
        cursor = 0;
        foreach (frames[lane]) begin
            frames[lane].delete();
            previous_cell[lane] = 0;
            for (int slot = 0; slot < DATA_SLOTS; slot++)
                slots[lane][slot] = '0;
        end
        foreach (pipe[stage])
            pipe[stage] = '0;
    endfunction

    function void check_owners(owners_t owners);
        foreach (frames[lane]) begin
            check(owners.active[lane].present == (frames[lane].size() != 0), "ACTIVE_PRESENCE");
            check(owners.next_owner[lane].present == (frames[lane].size() == 2), "NEXT_PRESENCE");
            if (frames[lane].size() != 0) begin
                frame_t frame = frames[lane][0];
                check(owners.active[lane] == frame.owner, "ACTIVE_OWNER");
                check(int'(owners.remaining[lane]) == (int'(frame.owner.metadata.length) + 7)/8 -
                      int'(frame.delivered)/8, "REMAINING");
            end
            if (frames[lane].size() == 2)
                check(owners.next_owner[lane] == frames[lane][1].owner, "NEXT_OWNER");
        end
    endfunction

    function int find_free(int lane);
        for (int slot = 0; slot < DATA_SLOTS; slot++)
            if (slots[lane][slot].state == FREE)
                return slot;
        return -1;
    endfunction

    function int next_unread(int lane);
        for (int index = 0; index < frames[lane].size(); index++)
            if (frames[lane][index].requested < int'(frames[lane][index].owner.metadata.cells))
                return index;
        return -1;
    endfunction

    function response_t check_issue(edge_t sample);
        response_t issued = '0;
        int winner = -1;
        int reader = -1;
        if (sample.old_state.running && sample.drive.initialized) begin
            for (int step = 0; step < N_TX; step++) begin
                int lane = (cursor + step) % N_TX;
                int unread = next_unread(lane);
                if (unread >= 0 && find_free(lane) >= 0) begin
                    winner = lane;
                    reader = unread;
                    break;
                end
            end
        end
        check(sample.read_command.enable == (winner >= 0) &&
              sample.issue.enable == (winner >= 0), "READ_SERVICE");
        if (winner >= 0) begin
            int slot = int'(sample.issue.slot);
            frame_t frame = frames[winner][reader];
            cell_id_t address = frame.next_address;
            bit has_next = frame.requested + 1 < int'(frame.owner.metadata.cells);
            check(sample.issue.egress == tx_id_t'(winner) && slot < DATA_SLOTS, "READ_ROUTE");
            check(slots[winner][slot].state == FREE, "READ_OLD_FREE");
            check(sample.read_command.address == address && sample.issue.cell_ref.address == address &&
                  sample.issue.cell_ref.desc == frame.owner.desc &&
                  int'(sample.issue.cell_ref.position) == frame.requested && valid_cell[address], "READ_OWNER");
            check(sample.tx_lookup.enable == has_next, "LINK_FINAL");
            if (has_next) begin
                check(sample.tx_lookup.address == address && valid_link[address] &&
                      sample.tx_next == successors[address], "LINK_TX_DATA");
                frame.next_address = successors[address];
            end
            issued = '{1, tx_id_t'(winner), data_slot_t'(slot), contents[address]};
            frames[winner][reader].requested++;
            frames[winner][reader].next_address = frame.next_address;
            cursor = (winner + 1) % N_TX;
            address_zero |= address == '0;
            address_high |= address == cell_id_t'(N_CELL-1);
            if (sample.write_command.enable && sample.write_command.address != address &&
                sample.write_command.address[0] == address[0])
                same_bank++;
            if (sample.append.enable && sample.abort_lookup.enable && has_next)
                simultaneous_lookup++;
        end else begin
            check(!sample.tx_lookup.enable, "LINK_WITHOUT_ISSUE");
            if (pipe[MEM_RD_LATENCY-1].present)
                bubbles++;
        end
        return issued;
    endfunction

    function void check_capture(edge_t sample);
        response_t due = pipe[MEM_RD_LATENCY-1];
        check(sample.capture.enable == due.present, "CAPTURE_EDGE");
        if (due.present) begin
            check(sample.capture.egress == due.lane && sample.capture.slot == due.slot &&
                  sample.capture.data == due.bytes, "CAPTURE_ROUTE_DATA");
            check(slots[due.lane][due.slot].state == OUTSTANDING, "CAPTURE_OWNERSHIP");
            slots[due.lane][due.slot].state = BUFFERED;
            slots[due.lane][due.slot].bytes = due.bytes;
        end
    endfunction

    function void check_presentation(edge_t sample, int lane);
        bit expected_valid = 0;
        bit final_frame = 0;
        bit final_cell = 0;
        bit accepted = 0;
        int slot = -1;
        int byte_count = 0;
        int offset = 0;
        frame_t frame;
        egress_t expected_offer = '0;

        if (frames[lane].size() != 0) begin
            frame = frames[lane][0];
            offset = int'(frame.delivered) % 64;
            for (int location = 0; location < DATA_SLOTS; location++) begin
                if (slots[lane][location].state == BUFFERED &&
                    slots[lane][location].cell_ref.desc == frame.owner.desc &&
                    int'(slots[lane][location].cell_ref.position) == int'(frame.delivered)/64)
                    slot = location;
            end
            expected_valid = sample.old_state.running && sample.drive.initialized && slot >= 0;
        end
        if (expected_valid) begin
            int bytes_left = int'(frame.owner.metadata.length) - int'(frame.delivered);
            byte_count = bytes_left < 8 ? bytes_left : 8;
            final_frame = bytes_left <= 8;
            final_cell = final_frame || offset == 56;
            expected_offer = '{valid: 1, beat: '0, source: frame.owner.metadata.source,
                destination: tx_id_t'(lane), traffic_class: class_id_t'(frame.owner.qid),
                length: frame.owner.metadata.length, tag_value: frame.owner.metadata.tag_value,
                original_ecn: frame.owner.metadata.original_ecn, mark_request: frame.owner.metadata.mark_request};
            expected_offer.beat.data = slots[lane][slot].bytes[8*offset+:64];
            expected_offer.beat.keep = 8'((1 << byte_count)-1);
            expected_offer.beat.last = final_frame;
            check(sample.egress[lane] == expected_offer, "OFFER_FULL_RECORD");
            if (final_frame && !sample.drive.ready[lane]) begin
                if (byte_count == 8)
                    holds_full++;
                else
                    holds_partial++;
            end
            if (!sample.drive.ready[lane] && frame.delivered == 0)
                first_stall++;
            if (previous_cell[lane] && offset == 0 && frame.delivered == 64 &&
                frame.owner.metadata.length == 16'd65)
                immediate_cell++;
            accepted = sample.drive.ready[lane];
        end
        check(sample.egress[lane].valid == expected_valid, "FIRST_ELIGIBLE_EDGE");
        check(sample.accepted[lane].beat == accepted &&
              sample.accepted[lane].frame_final == (accepted && final_frame), "SCHEDULER_FEEDBACK");
        check(sample.tx_present[lane] == (accepted && final_cell) &&
              sample.tx_final[lane] == (accepted && final_frame), "PHYSICAL_RETURN_MASKS");
        if (sample.drive.service) begin
            if (accepted)
                service_beats[lane]++;
            else if (frames[lane].size() == 0) begin
                idle_no_binding[lane]++;
                `uvm_info("SERVICE_IDLE", $sformatf("edge=%0d lane=%0d cause=no bound frame", edge_id, lane), UVM_LOW)
            end else begin
                idle_capture[lane]++;
                `uvm_info("SERVICE_IDLE", $sformatf("edge=%0d lane=%0d cause=next cell pending", edge_id, lane), UVM_LOW)
            end
        end
        previous_cell[lane] = accepted && final_cell;
        if (!accepted)
            return;

        delivered[lane]++;
        if (final_cell) begin
            check(sample.tx_cell[lane] == slots[lane][slot].cell_ref.address &&
                  sample.tx_desc[lane] == frame.owner.desc &&
                  sample.tx_qid[lane] == frame.owner.qid, "POOL_RETURN_OWNER");
            slots[lane][slot] = '0;
        end
        if (final_frame) begin
            frame_t retired = frames[lane].pop_front();
            int length = int'(retired.owner.metadata.length);
            completed_length[length] = 1;
            if (length >= 65 && length <= 72)
                keep_seen[length-65] = 1;
            if (frames[lane].size() != 0)
                promotions++;
        end else
            frames[lane][0].delivered += int'(byte_count);
    endfunction

    function void step(edge_t sample);
        response_t issued;
        edge_id++;
        if (!sample.drive.rst_n) begin
            check(!sample.read_command.enable && !sample.write_command.enable && !sample.capture.enable &&
                  !sample.append.enable && !sample.abort_lookup.enable && sample.tx_present == '0 &&
                  sample.tx_final == '0 && sample.accepted == '0, "RESET_SUPPRESSION");
            foreach (sample.egress[lane])
                check(!sample.egress[lane].valid, "RESET_OFFER");
            reset_state();
            return;
        end

        check_owners(sample.old_state);
        if (sample.drive.service)
            service_edges++;
        if (sample.drive.random_work && sample.old_state.running && sample.drive.initialized)
            random_edges++;
        if (&sample.tx_final)
            concurrent_returns++;
        foreach (frames[lane]) begin
            if (find_free(lane) < 0)
                all_full++;
            if (sample.egress[lane].valid && !sample.drive.ready[lane] &&
                ((sample.drive.ready & sample.tx_present) != 0))
                isolated_stall++;
        end

        issued = check_issue(sample);
        foreach (frames[lane])
            check_presentation(sample, lane);
        check_capture(sample);
        if (issued.present)
            slots[issued.lane][issued.slot] = '{OUTSTANDING, sample.issue.cell_ref, '0};

        for (int stage = MEM_RD_LATENCY-1; stage > 0; stage--)
            pipe[stage] = pipe[stage-1];
        pipe[0] = issued;

        foreach (frames[lane]) begin
            if (sample.binding[lane].present) begin
                queue_binding_t owner = sample.binding[lane];
                check(frames[lane].size() < 2, "BIND_CAPACITY");
                frames[lane].push_back('{owner, 0, 0, owner.metadata.first_cell});
            end
        end
        check_owners(sample.settled);

        check(sample.write_command.enable == (sample.drive.write_command.enable &&
              sample.old_state.running && sample.drive.initialized), "WRITE_COMMAND_ENABLE");
        check(sample.append.enable == (sample.drive.append.enable &&
              sample.old_state.running && sample.drive.initialized), "APPEND_ENABLE");
        if (sample.write_command.enable) begin
            check(sample.write_command == sample.drive.write_command, "WRITE_COMMAND_PAYLOAD");
            contents[sample.write_command.address] = sample.write_command.data;
            valid_cell[sample.write_command.address] = 1;
        end
        if (sample.abort_lookup.enable) begin
            cell_id_t address = sample.abort_lookup.address;
            check(sample.abort_lookup == sample.drive.abort_lookup && valid_link[address] &&
                  sample.abort_next == successors[address], "ABORT_LOOKUP");
        end
        if (sample.append.enable) begin
            check(sample.append == sample.drive.append, "APPEND_RECORD");
            successors[sample.append.predecessor] = sample.append.successor;
            valid_link[sample.append.predecessor] = 1;
        end
    endfunction

    function void finish_checks();
        foreach (frames[lane]) begin
            check(frames[lane].size() == 0, "UNDRAINED_FRAME");
            for (int slot = 0; slot < DATA_SLOTS; slot++)
                check(slots[lane][slot].state == FREE, "UNDRAINED_SLOT");
            `uvm_info("SERVICE", $sformatf(
                "lane=%0d beats=%0d edges=%0d no_binding=%0d waiting_for_cell=%0d", lane,
                service_beats[lane], service_edges, idle_no_binding[lane], idle_capture[lane]), UVM_LOW)
            check(service_beats[lane] > 0, "SERVICE_LANE");
        end
        foreach (pipe[stage])
            check(!pipe[stage].present, "UNDRAINED_ROUTE");
        check(random_edges >= 2048, "RANDOM_ACTIVE_EDGES");
        check(keep_seen == '1 && completed_length[60] && completed_length[64] &&
              completed_length[129] && completed_length[MAX_FRAME_BYTES], "LENGTH_COVERAGE");
        check(holds_full > 0 && holds_partial > 0 && first_stall > 0 && immediate_cell > 0 &&
              same_bank > 0 && simultaneous_lookup > 0 && all_full > 0 && isolated_stall > 0 &&
              concurrent_returns > 0 && promotions > 0 && bubbles > 0 && restart_pending > 0 &&
              address_zero && address_high, "SCENARIO_COVERAGE");
        `uvm_info("COVERAGE", $sformatf(
            "keep=%h full_hold=%0d partial_hold=%0d first_stall=%0d handoff=%0d same_bank=%0d triple_link=%0d full=%0d isolation=%0d simultaneous=%0d promotions=%0d bubbles=%0d pending_reset=%0d",
            keep_seen, holds_full, holds_partial, first_stall, immediate_cell, same_bank,
            simultaneous_lookup, all_full, isolated_stall, concurrent_returns, promotions,
            bubbles, restart_pending), UVM_LOW)
    endfunction
endclass
