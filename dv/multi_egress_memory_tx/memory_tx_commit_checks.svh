function automatic string check_commits(expectation_t expected);
    issue_t issue;
    capture_t capture;
    write_t producer_write;
    physical_slot_t pins;
    slot_t owner;
    bit reserve, fill, retire;

    issue = batch.memory.issue;
    capture = batch.memory.capture;
    producer_write = batch.memory.write_cell;
    if (!physical_memory.connected) return "MISSING_MEMORY_PINS";
    if (physical_memory.read_enable !== issue.present ||
        (issue.present && physical_memory.read_address !== issue.address))
        return "RAM_READ_COMMAND";
    if (physical_memory.tx_lookup_enable !== expected.issue.lookup ||
        (physical_memory.tx_lookup_enable &&
         physical_memory.tx_lookup_address !== expected.issue.address))
        return "TX_LINK_COMMAND";
    if (batch.memory.abort_lookup.present !== physical_memory.abort_requested ||
        (physical_memory.abort_requested &&
         batch.memory.abort_lookup.address !== physical_memory.abort_address))
        return "ABORT_LINK_COMMAND";
    if (physical_memory.append_enable !== (producer_write.present && producer_write.append) ||
        (physical_memory.append_enable &&
         (physical_memory.predecessor !== producer_write.predecessor ||
          physical_memory.successor !== producer_write.address)))
        return "LINK_APPEND_COMMAND";
    if (physical_memory.append_enable && physical_memory.settled_link !== producer_write.address)
        return "PHYSICAL_LINK_WRITE";

    for (int lane = 0; lane < model.ports; lane++) begin
        for (int slot = 0; slot < SLOT_COUNT; slot++) begin
            pins = physical_slots[lane][slot];
            owner = model.slots[lane][slot];
            if (!pins.connected) return "MISSING_SLOT_PINS";
            if (pins.before_edge.state !== owner.state) return "PHYSICAL_SLOT_PRESTATE";
            if (owner.state != FREE &&
                {pins.before_edge.desc, pins.before_edge.address, pins.before_edge.position} !==
                {owner.desc, owner.address, owner.position}) return "PHYSICAL_SLOT_OWNER";
            if (owner.state == BUFFERED && pins.before_edge.data !== owner.data)
                return "PHYSICAL_SLOT_PAYLOAD";

            reserve = issue.present && int'(issue.egress_id) == lane && int'(issue.slot) == slot;
            fill = expected.capture.present && int'(expected.capture.egress_id) == lane &&
                   int'(expected.capture.slot) == slot;
            retire = expected.returns[lane].cell_return &&
                     int'(expected.retire_slot[lane]) == slot;
            if (pins.reserve !== reserve) return "PHYSICAL_RESERVATION";
            if (pins.capture !== fill) return "PHYSICAL_CAPTURE";
            if (pins.retire !== retire) return "PHYSICAL_RETIREMENT";
            if (reserve && {pins.reservation.desc, pins.reservation.address, pins.reservation.position} !==
                           {expected.issue.desc, expected.issue.address, expected.issue.position})
                return "PHYSICAL_RESERVATION_OWNER";
            if (fill && pins.write_data !== expected.capture.data)
                return "PHYSICAL_CAPTURE_DATA";

            owner = pins.before_edge;
            if (reserve) begin
                owner.state = OUTSTANDING;
                owner.desc = expected.issue.desc;
                owner.address = expected.issue.address;
                owner.position = expected.issue.position;
            end
            if (fill) begin
                owner.state = BUFFERED;
                owner.data = expected.capture.data;
            end
            if (retire) owner.state = FREE;
            if (pins.after_edge.state !== owner.state) return "PHYSICAL_SLOT_TRANSITION";
            if ({pins.after_edge.desc, pins.after_edge.address, pins.after_edge.position} !==
                {owner.desc, owner.address, owner.position}) return "PHYSICAL_RESERVATION_WRITE";
            if (pins.after_edge.data !== owner.data) return "PHYSICAL_PAYLOAD_WRITE";
        end
    end
    checked_slot_edges++;
    return "";
endfunction

function automatic string check_frame_commits(expectation_t expected);
    physical_lane_t pins;
    physical_frame_t frame_slot;
    binding_t owner, incoming;
    int beats, writes;
    bit is_active, cleared;

    for (int lane = 0; lane < model.ports; lane++) begin
        pins = physical_frames[lane];
        incoming = batch.caller.binding[lane];
        writes = 0;
        if (!pins.connected) return "MISSING_FRAME_PINS";
        if (pins.feedback !== expected.accept[lane]) return "SCHEDULER_FEEDBACK";
        for (int slot = 0; slot < 2; slot++) begin
            frame_slot = pins.slots[slot];
            is_active = int'(pins.active_before) == slot;
            owner = model.ordered[lane][is_active ? 0 : 1].binding;
            beats = is_active ? model.remaining(lane) : model.frame_beats(owner);
            if (frame_slot.before_edge !== owner || int'(frame_slot.beats_before) != beats)
                return "PHYSICAL_FRAME_PRESTATE";
            cleared = is_active && expected.accept[lane].frame_final;
            if (frame_slot.clear_enable !== cleared || int'(frame_slot.destination) != slot)
                return "PHYSICAL_FRAME_CLEAR";
            if (frame_slot.write_enable) begin
                writes++;
                if (!incoming.present || (owner.present && !cleared) ||
                    frame_slot.write_data !== incoming) return "PHYSICAL_FRAME_WRITE";
                owner = incoming;
                beats = model.frame_beats(incoming);
            end else if (cleared) begin
                owner = '0;
                beats = 0;
            end else if (is_active && expected.accept[lane].beat) beats--;
            if (frame_slot.after_edge !== owner || int'(frame_slot.beats_after) != beats)
                return "PHYSICAL_FRAME_TRANSITION";
        end
        if (writes != int'(incoming.present)) return "PHYSICAL_FRAME_WRITE_COUNT";
        if (pins.slots[pins.active_after].after_edge !== batch.stream.active_after[lane] ||
            pins.slots[!pins.active_after].after_edge !== batch.stream.next_after[lane])
            return "PHYSICAL_FRAME_ROLE";
    end
    return "";
endfunction

function automatic void record_commits(bit failed);
    physical_slot_t pins;
    if (commits_file == 0) return;
    if (failed || physical_memory.read_enable || physical_memory.append_enable)
        $fdisplay(commits_file, "%0d memory %h", current_edge, physical_memory);
    for (int lane = 0; lane < model.ports; lane++) begin
        if (stage >= 2 && (failed || batch.caller.binding[lane].present ||
            batch.stream.accept[lane].frame_final))
            $fdisplay(commits_file, "%0d lane %0d frames %h", current_edge, lane, physical_frames[lane]);
        for (int slot = 0; slot < SLOT_COUNT; slot++) begin
            pins = physical_slots[lane][slot];
            if (failed || pins.reserve || pins.capture || pins.retire)
                $fdisplay(commits_file, "%0d lane %0d slot %0d %h", current_edge, lane, slot, pins);
        end
    end
endfunction

function automatic void check_async_slots(physical_slots_t pins);
    for (int lane = 0; lane < model.ports; lane++)
        for (int slot = 0; slot < SLOT_COUNT; slot++)
            require(pins[lane][slot].connected && !pins[lane][slot].reserve &&
                !pins[lane][slot].capture && !pins[lane][slot].retire &&
                pins[lane][slot].before_edge.state == FREE, "PHYSICAL_RESET_GATE");
endfunction
