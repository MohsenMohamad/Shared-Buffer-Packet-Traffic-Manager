typedef struct packed {
    frame_id_t identity;
    ingress_metadata_t header;
} captured_frame_t;

typedef struct packed {
    phase_t phase;
    captured_frame_t frame;
    qid_t qid;
    int credit;
    int remaining_beats;
} compact_owner_t;

class compact_caller_ledger;
    local captured_frame_t unserved[N_RX][$];
    local frame_sequence_t next_sequence[N_RX];
    compact_owner_t owner[N_DESC];
    local desc_id_t bound[N_TX][$];
    local bit published_before[N_DESC];
    local epoch_t previous_epoch[N_DESC];
    modeled_final_write_t due;
    bit rejected_capture;
    bit aborted_capture;

    function void reset();
        foreach (unserved[source]) begin
            unserved[source].delete();
            next_sequence[source] = 0;
        end
        foreach (owner[id]) owner[id] = '0;
        foreach (bound[lane]) bound[lane].delete();
        due = '0;
        rejected_capture = 0;
        aborted_capture = 0;
    endfunction

    function bit slot_available(int lane);
        return bound[lane].size() == 0 ||
            (bound[lane].size() == 1 && owner[bound[lane][0]].remaining_beats <= 16);
    endfunction

    function int reuse(desc_id_t id, epoch_t epoch);
        if (!published_before[id]) return 0;
        return previous_epoch[id] == epoch ? 1 : 2;
    endfunction

    function void capture(modeled_capture_t input_capture, epoch_t epoch);
        captured_frame_t frame;
        rx_id_t source = input_capture.ingress;
        frame.identity = {epoch, source, next_sequence[source]};
        next_sequence[source]++;
        frame.header = input_capture.header;
        unserved[source].push_back(frame);
    endfunction

    function bit admit(modeled_admission_t admission);
        rx_id_t source = admission.ingress;
        desc_id_t id = admission.desc;
        captured_frame_t frame;
        bit legal_route;
        int reserved = 0;
        int needed;
        if (unserved[source].size() == 0) return 0;
        frame = unserved[source][0];
        if (admission.header !== frame.header) return 0;
        legal_route = int'(frame.header.destination) < N_TX &&
            int'(frame.header.traffic_class) < N_CLASS;
        if (admission.qid_valid !== legal_route ||
            (legal_route && admission.qid !== qid_t'(N_CLASS*int'(frame.header.destination) +
                                                     int'(frame.header.traffic_class)))) return 0;
        if (admission.result == 2'd1) begin
            if (admission.reserved != 0) return 0;
            frame = unserved[source].pop_front();
            rejected_capture = 1;
            return 1;
        end
        needed = (int'(frame.header.length) + 63) / 64;
        foreach (owner[other]) reserved += owner[other].credit;
        if (admission.result !== 2'd0 || !legal_route ||
            !(int'(frame.header.length) inside {[MIN_FRAME_BYTES:MAX_FRAME_BYTES]}) ||
            int'(admission.reserved) != needed || owner[id].phase != FREE ||
            reserved + needed > N_CELL) return 0;
        frame = unserved[source].pop_front();
        owner[id] = '{RECEIVING, frame, admission.qid, needed, (int'(frame.header.length)+7)/8};
        return 1;
    endfunction

    function bit valid_write(modeled_final_write_t write_commit);
        desc_id_t id = write_commit.desc;
        return owner[id].phase == RECEIVING && write_commit.cells != 0 &&
            int'(write_commit.cells) == owner[id].credit &&
            int'(write_commit.mark_threshold) inside {[1:N_CELL]} &&
            (!due.present || id != due.desc);
    endfunction

    function publication_t due_publication();
        publication_t publication = '0;
        compact_owner_t record = owner[due.desc];
        int pre_credit = 0;
        if (!due.present) return publication;
        foreach (owner[id])
            if (owner[id].qid == record.qid) pre_credit += owner[id].credit;
        publication.present = 1;
        publication.owner = {record.frame.identity, record.qid, due.desc, record.frame.header.tag_value};
        publication.head = due.first_cell;
        publication.cells = due.cells;
        publication.length = record.frame.header.length;
        publication.original_ecn = record.frame.header.original_ecn;
        publication.mark_request = due.mark_enabled && pre_credit >= int'(due.mark_threshold) &&
            (publication.original_ecn inside {2'b01, 2'b10});
        return publication;
    endfunction

    function bit valid_returns(modeled_actions_t events);
        for (int lane = 0; lane < N_TX; lane++) begin
            modeled_tx_t beat = events.tx_accepted[lane];
            modeled_cell_return_t cell_return = events.cell_returned[lane];
            modeled_id_t desc_return = events.desc_returned[lane];
            desc_id_t id;
            if (cell_return.present !== (beat.present && beat.cell_last) ||
                desc_return.present !== (beat.present && beat.frame_last)) return 0;
            if (!beat.present) continue;
            if (bound[lane].size() == 0) return 0;
            id = bound[lane][0];
            if (beat.desc !== id || owner[id].phase != TRANSMITTING ||
                owner[id].credit <= 0) return 0;
            if (cell_return.present &&
                (cell_return.desc !== id || cell_return.address !== beat.address ||
                 (owner[id].credit == 1) != beat.frame_last)) return 0;
            if (desc_return.present && (!cell_return.present || desc_return.desc !== id)) return 0;
        end
        if (events.desc_returned[N_TX].present !== events.cleanup.present) return 0;
        if (events.cleanup.present) begin
            desc_id_t id = events.cleanup.desc;
            if (owner[id].phase != ABORTING || int'(events.cleanup.credit) != owner[id].credit ||
                events.desc_returned[N_TX].desc !== id) return 0;
        end
        return 1;
    endfunction

    function void apply_returns(modeled_actions_t events);
        for (int lane = 0; lane < N_TX; lane++) begin
            desc_id_t id;
            if (!events.cell_returned[lane].present) continue;
            id = bound[lane][0];
            if (events.desc_returned[lane].present) begin
                id = bound[lane].pop_front();
                owner[id] = '0;
            end else begin
                owner[id].credit--;
                owner[id].remaining_beats -= 8;
            end
        end
        if (events.cleanup.present) owner[events.cleanup.desc] = '0;
    endfunction

    function bit abort_frame(modeled_abort_t abort_mark);
        desc_id_t id = abort_mark.desc;
        if (owner[id].phase != RECEIVING || owner[id].frame.identity.source !== abort_mark.ingress ||
            int'(abort_mark.credit) != owner[id].credit ||
            (due.present && due.desc == id)) return 0;
        owner[id].phase = ABORTING;
        aborted_capture = 1;
        return 1;
    endfunction

    function void publish(publication_t publication, epoch_t epoch);
        desc_id_t id = publication.owner.desc;
        owner[id].phase = QUEUED;
        published_before[id] = 1;
        previous_epoch[id] = epoch;
    endfunction

    function void bind_head(int lane, desc_id_t id);
        owner[id].phase = TRANSMITTING;
        bound[lane].push_back(id);
    endfunction

    function bit drained();
        if (due.present) return 0;
        foreach (owner[id]) if (owner[id].phase != FREE) return 0;
        foreach (unserved[source]) if (unserved[source].size() != 0) return 0;
        foreach (bound[lane]) if (bound[lane].size() != 0) return 0;
        return 1;
    endfunction
endclass
