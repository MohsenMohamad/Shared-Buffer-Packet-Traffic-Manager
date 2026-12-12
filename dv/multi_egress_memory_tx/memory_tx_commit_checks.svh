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
    if (physical_memory.append_enable !== (producer_write.present && producer_write.append) ||
        (physical_memory.append_enable &&
         (physical_memory.predecessor !== producer_write.predecessor ||
          physical_memory.successor !== producer_write.address)))
        return "LINK_APPEND_COMMAND";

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

function automatic void check_async_slots(physical_slots_t pins);
    for (int lane = 0; lane < model.ports; lane++)
        for (int slot = 0; slot < SLOT_COUNT; slot++)
            require(pins[lane][slot].connected && !pins[lane][slot].reserve &&
                !pins[lane][slot].capture && !pins[lane][slot].retire &&
                pins[lane][slot].before_edge.state == FREE, "PHYSICAL_RESET_GATE");
endfunction
