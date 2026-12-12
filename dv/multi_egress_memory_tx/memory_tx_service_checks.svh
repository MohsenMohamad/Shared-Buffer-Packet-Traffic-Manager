bit service_measure;
string service_mode;
typedef enum int {
    SOURCE_SUPPLY, ASSEMBLY_VISIBILITY, WRITE_ARBITRATION, FINAL_WRITE,
    PUBLICATION_VISIBILITY, BIND_VISIBILITY, READ_ARBITRATION, READ_ISSUE,
    PREFETCH_CREDIT, RAM_RESPONSE, ELIGIBLE_WITHHELD, QUEUED_UNBOUND
} service_gap_t;
int service_gaps[MAX_PORTS][12];
int service_run_edges;
int service_supplied_frames[MAX_PORTS], service_supplied_bytes[MAX_PORTS];
int service_beats[MAX_PORTS], service_bytes[MAX_PORTS], service_ready_idle[MAX_PORTS];
int service_wait[MAX_PORTS], service_occupancy[MAX_PORTS][SLOT_COUNT+1];
int service_handoff_misses[MAX_PORTS], service_no_owner[MAX_PORTS], service_missing_cell[MAX_PORTS];

function automatic service_gap_t service_gap(int lane, expectation_t expected);
    frame_t owner;
    bit reserved, queued, publishing, writing_final;
    owner = model.ordered[lane][0];
    if (expected.offer[lane].valid) return ELIGIBLE_WITHHELD;
    if (owner.binding.present) begin
        if (owner.issued_cells > owner.accepted_beats / 8) return RAM_RESPONSE;
        if (model.free_slots(lane) == 0) return PREFETCH_CREDIT;
        if (expected.issue.present && int'(expected.issue.egress_id) == lane) return READ_ISSUE;
        return READ_ARBITRATION;
    end
    if (batch.caller.binding[lane].present) return BIND_VISIBILITY;
    for (int id = 0; id < model.descriptors; id++) begin
        if (!reserved_owner[id].present || int'(reserved_owner[id].metadata.egress_id) != lane)
            continue;
        reserved = 1;
        queued |= published[id];
        publishing |= next_publication.present && next_publication.desc == desc_id_t'(id);
        writing_final |= batch.memory.write_cell.present &&
            batch.memory.write_cell.desc == desc_id_t'(id) &&
            int'(batch.memory.write_cell.position) + 1 == int'(reserved_owner[id].cells);
    end
    if (queued) return QUEUED_UNBOUND;
    if (publishing) return PUBLICATION_VISIBILITY;
    if (writing_final) return FINAL_WRITE;
    if (!reserved) return SOURCE_SUPPLY;
    if (service_mode != "balanced" || upstream.service_staged[lane]) return WRITE_ARBITRATION;
    return ASSEMBLY_VISIBILITY;
endfunction

function automatic void measure_service(expectation_t expected);
    int occupied;
    service_gap_t cause;
    if (!service_measure || !batch.caller.reset_n || !batch.caller.initialized ||
        !batch.caller.running) return;
    if (service_run_edges >= SERVICE_WARMUP && service_run_edges < SERVICE_WARMUP + SERVICE_EDGES) begin
        for (int lane = 0; lane < model.ports; lane++) begin
            if (upstream.arrivals[lane].present) begin
                service_supplied_frames[lane]++;
                service_supplied_bytes[lane] += int'(upstream.arrivals[lane].metadata.length);
            end
            if (batch.stream.accept[lane].beat) begin
                service_beats[lane]++;
                service_bytes[lane] += $countones(batch.stream.offer[lane].keep);
            end
            if (batch.caller.ready[lane] && !batch.stream.offer[lane].valid) begin
                cause = service_gap(lane, expected);
                service_gaps[lane][cause]++;
                require(cause != ELIGIBLE_WITHHELD && cause != QUEUED_UNBOUND, "SERVICE_UNEXPLAINED_GATE");
                if (service_mode inside {"balanced","mix"})
                    $display("TX_SERVICE_GAP mode=%s edge=%0d lane=%0d cause=%s owner=%0b desc=%0d beat=%0d issued=%0d request=%0b winner=%0d due=%0b publish=%0b bind=%0b write=%0b write_desc=%0d",
                        service_mode, service_run_edges, lane, cause.name(),
                        model.ordered[lane][0].binding.present, model.ordered[lane][0].binding.desc,
                        model.ordered[lane][0].accepted_beats, model.ordered[lane][0].issued_cells,
                        expected.requesters[lane], expected.issue.present ? int'(expected.issue.egress_id) : -1,
                        expected.capture.present && int'(expected.capture.egress_id) == lane,
                        upstream.publication.present && int'(upstream.publication.metadata.egress_id) == lane,
                        batch.caller.binding[lane].present, batch.memory.write_cell.present,
                        batch.memory.write_cell.desc);
                service_ready_idle[lane]++;
                if (!model.ordered[lane][0].binding.present) service_no_owner[lane]++;
                else begin
                    service_missing_cell[lane]++;
                    if (model.ordered[lane][0].accepted_beats == 0)
                        service_handoff_misses[lane]++;
                end
            end
            if (expected.requesters[lane] && !(batch.memory.issue.present &&
                int'(batch.memory.issue.egress_id) == lane)) service_wait[lane]++;
            occupied = SLOT_COUNT - $countones(model.free_slots(lane));
            service_occupancy[lane][occupied]++;
        end
    end
    service_run_edges++;
endfunction

function automatic void finish_service();
    int observed_edges, explained;
    service_gap_t cause;
    for (int lane = 0; lane < model.ports; lane++) begin
        observed_edges = 0;
        foreach (service_occupancy[p, occupancy])
            if (p == lane) observed_edges += service_occupancy[p][occupancy];
        require(observed_edges == SERVICE_EDGES && service_supplied_frames[lane] > 0 &&
            service_beats[lane] > 0, "SERVICE_MEASUREMENT_WINDOW");
        require(service_ready_idle[lane] == service_no_owner[lane] + service_missing_cell[lane],
                "SERVICE_BUBBLE_ACCOUNTING");
        explained = 0;
        for (int index = 0; index < 12; index++) begin
            explained += service_gaps[lane][index];
            cause = service_gap_t'(index);
            if (service_gaps[lane][index] != 0)
                $display("TX_SERVICE_CAUSE lane=%0d cause=%s edges=%0d",
                         lane, cause.name(), service_gaps[lane][index]);
        end
        require(explained == service_ready_idle[lane], "SERVICE_CAUSE_ACCOUNTING");
        $display("TX_SERVICE egress=%0d edges=%0d supplied_frames=%0d supplied_bytes=%0d beats=%0d useful_bytes=%0d ready_idle=%0d no_owner=%0d missing_cell=%0d arbitration_wait=%0d first_cell_misses=%0d occupancy=%p",
            lane, observed_edges, service_supplied_frames[lane], service_supplied_bytes[lane],
            service_beats[lane], service_bytes[lane], service_ready_idle[lane], service_no_owner[lane],
            service_missing_cell[lane], service_wait[lane], service_handoff_misses[lane], service_occupancy[lane]);
        if (service_mode == "balanced")
            require(service_beats[lane] == SERVICE_EDGES && service_ready_idle[lane] == 0,
                    "BALANCED_SERVICE_GAP");
    end
endfunction
