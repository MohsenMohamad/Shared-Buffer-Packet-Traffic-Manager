typedef enum int {
    MISSING_ISSUE, BAD_ADDRESS, DUPLICATE_ISSUE, BAD_WINNER, GAP_CURSOR,
    ROUTE_SWAP, BAD_SLOT, EARLY_CAPTURE, LATE_CAPTURE, BUBBLE_WRITE,
    BAD_LINK, LOST_HIGH_LANE, BORROWED_CREDIT, FIRST_BEAT_DELAY,
    CELL_HANDOFF_DELAY, BAD_BYTE, BAD_KEEP, BAD_METADATA, UNSTABLE_OFFER,
    EARLY_RETURN, DOUBLE_RETURN, RESET_CAPTURE, MISSING_LAST,
    MISSING_CAPTURE, DUPLICATE_CAPTURE, WRONG_RETURN, WRONG_CAPTURE_DATA,
    WRONG_FEEDBACK, MISSING_FINAL_BEAT
} fault_t;

bit seen[fault_t];
capture_t previous_capture;

function automatic string plant_read(fault_t fault, ref tx_edge_t altered,
                                    expectation_t expected);
    issue_t issue, other_issue;
    capture_t capture;
    int port_id;
    issue = altered.memory.issue;
    capture = altered.memory.capture;
    case (fault)
        MISSING_ISSUE: if (issue.present) begin
            altered.memory.issue = '0;
            altered.memory.issue_count = 0;
            return "MEM-08";
        end
        BAD_ADDRESS: if (issue.present) begin
            altered.memory.issue.address ^= 1;
            return "READ_ADDRESS";
        end
        DUPLICATE_ISSUE: if (issue.present) begin
            altered.memory.issue_count = 2;
            return "DUPLICATE_ISSUE";
        end
        BAD_WINNER: if ($countones(expected.requesters) > 1) begin
            for (port_id = 0; port_id < model.ports; port_id++) begin
                if (!expected.requesters[port_id] || int'(issue.egress_id) == port_id) continue;
                altered.memory.issue.egress_id = 2'(port_id);
                return "MEM-08";
            end
        end
        GAP_CURSOR: if (!issue.present && model.cursor != 0) begin
            altered.memory.cursor_after = 0;
            return "CURSOR_AFTER";
        end
        ROUTE_SWAP: if (capture.present) begin
            other_issue = model.latency == 2 ? model.due[0].route : issue;
            if (other_issue.present &&
                (other_issue.egress_id != capture.egress_id || other_issue.slot != capture.slot) &&
                (model.latency == 2 ? model.due[0].image : model.image[issue.address]) ==
                    capture.data) begin
                altered.memory.capture.egress_id = other_issue.egress_id;
                altered.memory.capture.slot = other_issue.slot;
                return "CAPTURE_ROUTE";
            end
        end
        BAD_SLOT: if (issue.present) begin
            altered.memory.issue.slot = 7;
            return "ISSUE_SLOT";
        end
        EARLY_CAPTURE: if (!capture.present && altered.caller.running) begin
            other_issue = model.latency == 2 ? model.due[0].route : issue;
            if (other_issue.present) begin
                altered.memory.capture = '{1, other_issue.egress_id, other_issue.slot,
                    model.latency == 2 ? model.due[0].image : model.image[issue.address]};
                altered.memory.capture_count = 1;
                return "CAPTURE_EDGE";
            end
        end
        LATE_CAPTURE: if (capture.present && !issue.present) begin
            // Omitting the due write is the first observable effect of delaying it.
            altered.memory.capture = '0;
            altered.memory.capture_count = 0;
            return "CAPTURE_EDGE";
        end
        BUBBLE_WRITE: if (!capture.present && altered.caller.running &&
                          !issue.present && !previous_capture.present) begin
            altered.memory.capture = '{1, 0, 0, altered.memory.raw_read_data};
            altered.memory.capture_count = 1;
            return "CAPTURE_EDGE";
        end
        BAD_LINK: if (issue.lookup) begin
            altered.memory.issue.next_cell ^= 1;
            return "TX_LINK";
        end
        BORROWED_CREDIT: for (port_id = 0; port_id < model.ports; port_id++) begin
            if (model.free_slots(port_id) != 0 || model.unread_role(port_id) < 0 ||
                !expected.returns[port_id].cell_return) continue;
            altered.memory.issue = '{1, 2'(port_id), expected.retire_slot[port_id],
                '0, '0, '0, '0, '0};
            altered.memory.issue_count = 1;
            return "ISSUE_CREDIT";
        end
        RESET_CAPTURE: if (!altered.caller.reset_n && altered.memory.raw_read_data != 0) begin
            altered.memory.capture = '{1, 0, 0, altered.memory.raw_read_data};
            altered.memory.capture_count = 1;
            return "RESET_GATE";
        end
        MISSING_CAPTURE: if (capture.present) begin
            altered.memory.capture = '0;
            altered.memory.capture_count = 0;
            return "CAPTURE_EDGE";
        end
        DUPLICATE_CAPTURE: if (capture.present) begin
            altered.memory.capture_count = 2;
            return "DUPLICATE_CAPTURE";
        end
        WRONG_CAPTURE_DATA: if (capture.present) begin
            altered.memory.capture.data ^= 1;
            return "CAPTURE_DATA";
        end
        default: ;
    endcase
    return "";
endfunction

function automatic string plant_stream(fault_t fault, ref tx_edge_t altered,
                                      expectation_t expected);
    offer_t offer;
    bit held_offer;
    for (int port_id = 0; port_id < model.ports; port_id++) begin
        offer = altered.stream.offer[port_id];
        held_offer = model.held[port_id].valid;
        case (fault)
            LOST_HIGH_LANE: if (port_id == model.ports - 1 &&
                                expected.returns[port_id].cell_return) begin
                altered.stream.returns[port_id] = '0;
                altered.stream.return_count[port_id] = 0;
                return "RETURN";
            end
            FIRST_BEAT_DELAY: if (offer.valid && !held_offer && !altered.caller.ready[port_id] &&
                                  model.ordered[port_id][0].accepted_beats == 0) begin
                altered.stream.offer[port_id] = '0;
                return "MEM-09";
            end
            CELL_HANDOFF_DELAY: if (offer.valid && !held_offer && !altered.caller.ready[port_id] &&
                                     offer.metadata.length == 65 && offer.keep == 8'h01) begin
                altered.stream.offer[port_id] = '0;
                return "MEM-09";
            end
            BAD_BYTE: if (offer.valid && !held_offer) begin
                altered.stream.offer[port_id].data ^= 1;
                return "BYTE";
            end
            BAD_KEEP: if (offer.valid && offer.last && !held_offer) begin
                altered.stream.offer[port_id].keep ^= 1;
                return "KEEP";
            end
            BAD_METADATA: if (offer.valid && !held_offer) begin
                altered.stream.offer[port_id].metadata.tag_value ^= 1;
                return "METADATA";
            end
            UNSTABLE_OFFER: if (offer.valid && held_offer) begin
                altered.stream.offer[port_id].data ^= 64'h8000000000000000;
                return "HELD_OFFER";
            end
            EARLY_RETURN: if (offer.valid && offer.last && !altered.caller.ready[port_id]) begin
                altered.stream.returns[port_id].desc_return = 1;
                altered.stream.return_count[port_id] = 1;
                return "RETURN";
            end
            DOUBLE_RETURN: if (expected.returns[port_id].cell_return) begin
                altered.stream.return_count[port_id] = 2;
                return "DUPLICATE_RETURN";
            end
            MISSING_FINAL_BEAT: if (offer.valid && offer.last &&
                                   altered.caller.ready[port_id]) begin
                altered.stream.offer[port_id] = '0;
                altered.stream.accept[port_id] = '0;
                altered.stream.returns[port_id] = '0;
                altered.stream.return_count[port_id] = 0;
                return "MEM-09";
            end
            MISSING_LAST: if (offer.valid && offer.last && !held_offer) begin
                altered.stream.offer[port_id].last = 0;
                return "LAST";
            end
            WRONG_RETURN: if (expected.returns[port_id].cell_return) begin
                altered.stream.returns[port_id].address ^= 1;
                return "RETURN";
            end
            WRONG_FEEDBACK: if (expected.accept[port_id].beat) begin
                altered.stream.accept[port_id].beat = 0;
                return "FEEDBACK";
            end
            default: ;
        endcase
    end
    return "";
endfunction

function automatic void qualify_faults(tx_edge_t legal, expectation_t expected);
    fault_t fault;
    tx_edge_t altered;
    string detector;
    fault = fault.first();
    do begin
        if (!seen.exists(fault)) begin
            altered = legal;
            detector = plant_read(fault, altered, expected);
            if (detector == "") detector = plant_stream(fault, altered, expected);
            if (detector != "") begin
                require(compare(altered, expected) == detector, fault.name());
                seen[fault] = 1;
                $display("MEMORY_TX_DETECTOR %s %s edge=%0d", fault.name(), detector, current_edge);
            end
        end
        fault = fault.next();
    end while (fault != fault.first());
    previous_capture = legal.memory.capture;
endfunction

function automatic void finish_faults();
    fault_t fault;
    fault = fault.first();
    do begin
        if (model.ports != 2 || fault != BORROWED_CREDIT)
            require(seen.exists(fault), {"MISSING_TRIGGER_", fault.name()});
        fault = fault.next();
    end while (fault != fault.first());
    $display("MEMORY_TX_EVENT_DETECTORS %0d", seen.num());
endfunction
