bit service_measure;
int service_run_edges;
int service_supplied_frames[MAX_PORTS], service_supplied_bytes[MAX_PORTS];
int service_beats[MAX_PORTS], service_bytes[MAX_PORTS], service_ready_idle[MAX_PORTS];
int service_wait[MAX_PORTS], service_occupancy[MAX_PORTS][SLOT_COUNT+1];
int service_handoff_misses[MAX_PORTS], service_no_owner[MAX_PORTS], service_missing_cell[MAX_PORTS];

function automatic void measure_service(expectation_t expected);
    int occupied;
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
    int observed_edges;
    for (int lane = 0; lane < model.ports; lane++) begin
        observed_edges = 0;
        foreach (service_occupancy[p, occupancy])
            if (p == lane) observed_edges += service_occupancy[p][occupancy];
        require(observed_edges == SERVICE_EDGES && service_supplied_frames[lane] > 0 &&
            service_beats[lane] > 0, "SERVICE_MEASUREMENT_WINDOW");
        require(service_ready_idle[lane] == service_no_owner[lane] + service_missing_cell[lane],
                "SERVICE_BUBBLE_ACCOUNTING");
        $display("TX_SERVICE egress=%0d edges=%0d supplied_frames=%0d supplied_bytes=%0d beats=%0d useful_bytes=%0d ready_idle=%0d no_owner=%0d missing_cell=%0d arbitration_wait=%0d first_cell_misses=%0d occupancy=%p",
            lane, observed_edges, service_supplied_frames[lane], service_supplied_bytes[lane],
            service_beats[lane], service_bytes[lane], service_ready_idle[lane], service_no_owner[lane],
            service_missing_cell[lane], service_wait[lane], service_handoff_misses[lane], service_occupancy[lane]);
    end
endfunction
