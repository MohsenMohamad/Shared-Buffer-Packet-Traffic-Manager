typedef struct packed {
    phase_t phase;
    publication_t publication;
    int credit;
    int rank;
} driver_descriptor_t;

class queue_driver extends uvm_component;
    local virtual queue_observation_if observation;
    local virtual queue_caller_if caller;
    local queue_scoreboard scoreboard;
    local driver_descriptor_t ledger[N_DESC];
    local frame_sequence_t sequence_number[N_RX];
    local int unsigned random_state;
    local int rank_counter;
    local epoch_t epoch;
`ifdef QUEUE_COMPACT_PREPARATION
    local modeled_capture_t capture;
    local modeled_final_write_t final_write;
    localparam bit CHECK_TX_LOOKAHEAD = 1;
`elsif QUEUE_PRODUCTION
    localparam bit CHECK_TX_LOOKAHEAD = 1;
`else
    localparam bit CHECK_TX_LOOKAHEAD = 0;
`endif

    function new(string name, uvm_component parent, virtual queue_observation_if observation_bus,
                 virtual queue_caller_if caller_bus, queue_scoreboard checker_handle);
        super.new(name, parent);
        observation = observation_bus;
        caller = caller_bus;
        scoreboard = checker_handle;
    endfunction

    function int free_id(int start = 0);
        for (int offset = 0; offset < N_DESC; offset++) begin
            int id = (start + offset) % N_DESC;
            if (ledger[id].phase == FREE) return id;
        end
        return -1;
    endfunction

    function int find_phase(phase_t phase, int start = 0);
        for (int offset = 0; offset < N_DESC; offset++) begin
            int id = (start + offset) % N_DESC;
            if (ledger[id].phase == phase) return id;
        end
        return -1;
    endfunction

    function int oldest(phase_t phase, int route);
        int oldest_id = -1;
        foreach (ledger[id]) begin
            int qid = int'(ledger[id].publication.owner.qid);
            int key = phase == TRANSMITTING ? qid / N_CLASS : qid;
            if (ledger[id].phase != phase || key != route) continue;
            if (oldest_id < 0 || ledger[id].rank < ledger[oldest_id].rank) oldest_id = id;
        end
        return oldest_id;
    endfunction

    function int tx_slots(int lane);
        int slots = 0;
        foreach (ledger[id])
            if (ledger[id].phase == TRANSMITTING &&
                lane_of(ledger[id].publication.owner.qid) == lane) slots++;
        return slots;
    endfunction

    function bit can_select(int lane);
        if (tx_slots(lane) >= TX_FRAME_SLOTS) return 0;
        if (CHECK_TX_LOOKAHEAD) begin
            int id = oldest(TRANSMITTING, lane);
            if (id >= 0) begin
                publication_t packet = ledger[id].publication;
                int beats = (int'(packet.length) + 7) / 8;
                int retired_cells = int'(packet.cells) - ledger[id].credit;
                return beats <= 16 + 8 * retired_cells;
            end
        end
        return 1;
    endfunction

    function int total_credit();
        int credit = 0;
        foreach (ledger[id]) credit += ledger[id].credit;
        return credit;
    endfunction

    function int unsigned random_word();
        random_state ^= random_state << 13;
        random_state ^= random_state >> 17;
        random_state ^= random_state << 5;
        return random_state;
    endfunction

    function void grant(ref caller_t request, input int id, int qid, int length, int ecn_mark,
                        logic [15:0] tag_value = 16'hcc55, int source = 0,
                        int first_cell = -1);
        publication_t publication = '0;
        if (id < 0 || ledger[id].phase != FREE) $fatal(1, "invalid driver reservation id=%0d", id);
        publication.present = 1;
        publication.owner = {epoch, rx_id_t'(source), sequence_number[source]++, qid_t'(qid),
                             desc_id_t'(id), tag_value};
        publication.head = cell_id_t'(first_cell < 0 ? id : first_cell);
        publication.length = 16'(length);
        publication.cells = cell_count_t'((length + 63) / 64);
        publication.original_ecn = 2'(ecn_mark >> 1);
        publication.mark_request = 1'(ecn_mark);
        ledger[id].publication = publication;
        request.admission.present = 1;
        request.admission.frame = publication.owner.frame;
        request.admission.metadata.length = publication.length;
        request.admission.metadata.destination = 8'(qid / N_CLASS);
        request.admission.metadata.traffic_class = 8'(qid % N_CLASS);
        request.admission.metadata.tag_value = tag_value;
        request.admission.metadata.original_ecn = publication.original_ecn;
        request.admission.result = GRANT;
        request.admission.qid_valid = 1;
        request.admission.qid = publication.owner.qid;
        request.admission.requested = publication.cells;
        request.admission.desc = desc_id_t'(id);
    endfunction

    function void retire(ref caller_t request, input int lane);
        int id = oldest(TRANSMITTING, lane);
        if (id >= 0)
            request.tx_retire[lane] = {1'b1, ledger[id].publication.owner, ledger[id].publication.head};
    endfunction

    function void set_selection(ref caller_t request, input int qid);
        request.selected[qid / N_CLASS] = {1'b1, qid_t'(qid)};
    endfunction

    function void advance_ledger(caller_t request);
        int popped[N_TX];
        foreach (popped[lane]) begin
            popped[lane] = -1;
            if (request.selected[lane].valid)
                popped[lane] = oldest(QUEUED, int'(request.selected[lane].qid));
        end
        for (int lane = 0; lane < N_TX; lane++) begin
            if (request.tx_retire[lane].present) begin
                int id = int'(request.tx_retire[lane].owner.desc);
                ledger[id].credit--;
                if (ledger[id].credit == 0) ledger[id].phase = FREE;
            end
            if (popped[lane] >= 0) begin
                ledger[popped[lane]].phase = TRANSMITTING;
                ledger[popped[lane]].rank = rank_counter++;
            end
        end
        if (request.cleanup.present && request.cleanup.done) ledger[request.cleanup.owner.desc] = '0;
        if (request.admission.present && request.admission.result == GRANT) begin
            int id = int'(request.admission.desc);
            ledger[id].phase = RECEIVING;
            ledger[id].credit = int'(request.admission.requested);
        end
        if (request.abort_mark.present) ledger[request.abort_mark.owner.desc].phase = ABORTING;
        if (request.publication.present) begin
            int id = int'(request.publication.owner.desc);
            ledger[id].phase = QUEUED;
            ledger[id].rank = rank_counter++;
        end
    endfunction

    task step(caller_t request = '0, detector_t fault = LEGAL, detector_t expected = LEGAL,
              bit reset_n = 1, bit poison_absent = 0);
`ifdef QUEUE_COMPACT_PREPARATION
        if (reset_n && (request.admission.present || request.publication.present)) begin
            if (request.admission.present)
                capture = {1'b1, request.admission.frame.source, request.admission.metadata};
            if (request.publication.present) begin
                publication_t staged = ledger[request.publication.owner.desc].publication;
                final_write = {1'b1, staged.owner.desc, staged.head, staged.cells,
                               staged.mark_request, cell_count_t'(1)};
            end
            drive('0, LEGAL, LEGAL, 1, 0);
            capture = '0;
            final_write = '0;
        end
`endif
        drive(request, fault, expected, reset_n, poison_absent);
    endtask

    task drive(caller_t request, detector_t fault, detector_t expected, bit reset_n, bit poison_absent);
        int prior_samples;
        @(negedge observation.clk);
        prior_samples = scoreboard.samples;
        caller.request = request;
        caller.fault = fault;
`ifdef QUEUE_COMPACT_PREPARATION
        caller.capture = capture;
        caller.final_write = final_write;
`endif
        caller.poison_absent = poison_absent;
        observation.epoch = epoch;
        observation.reset_n = reset_n;
        @(posedge observation.clk);
        #2;
        if (scoreboard.samples != prior_samples + 1)
            $fatal(1, "QUEUE_SAMPLE_COUNT cycle=%0d", prior_samples);
        if (scoreboard.last_detector != expected)
            $fatal(1, "QUEUE_DETECTOR expected=%s observed=%s cycle=%0d",
                   expected.name(), scoreboard.last_detector.name(), prior_samples);
        if (expected != LEGAL) $display("QUEUE_EXPECTED_DETECTION %s", expected.name());
        if (reset_n) advance_ledger(request);
    endtask

    task reset_epoch();
        foreach (ledger[id]) ledger[id] = '0;
        foreach (sequence_number[source]) sequence_number[source] = 0;
        rank_counter = 0;
        step('0, LEGAL, LEGAL, 0);
        step('0, LEGAL, LEGAL, 0);
        epoch++;
        step();
    endtask

    task stage(output int id, input int qid, input int selected_id = -1,
               input int ecn_mark = 0, input int length = 60);
        caller_t request = '0;
        id = selected_id < 0 ? free_id() : selected_id;
        grant(request, id, qid, length, ecn_mark);
        step(request);
    endtask

    task append_packet(int qid, int id = -1, int ecn_mark = 0, int length = 60);
        caller_t request = '0;
        int actual_id;
        stage(actual_id, qid, id, ecn_mark, length);
        request.publication = ledger[actual_id].publication;
        step(request);
    endtask

    task drain();
        int limit = 2 * (N_CELL + N_DESC + 1);
        while (total_credit() > 0 && limit > 0) begin
            caller_t request = '0;
            int cleanup_id = find_phase(ABORTING);
            int ready_id = find_phase(RECEIVING);
            if (cleanup_id >= 0)
                request.cleanup = {1'b1, ledger[cleanup_id].publication.owner, 1'b1,
                                   cell_count_t'(ledger[cleanup_id].credit)};
            if (ready_id >= 0) request.publication = ledger[ready_id].publication;
            for (int lane = 0; lane < N_TX; lane++) begin
                retire(request, lane);
                if (!can_select(lane)) continue;
                for (int traffic_class = 0; traffic_class < N_CLASS; traffic_class++) begin
                    int qid = lane * N_CLASS + traffic_class;
                    if (oldest(QUEUED, qid) >= 0) begin
                        set_selection(request, qid);
                        break;
                    end
                end
            end
            step(request);
            limit--;
        end
        step();
        if (!scoreboard.drained() || total_credit() != 0)
            $fatal(1, "QUEUE_DRAIN incomplete");
    endtask

`ifdef QUEUE_PRODUCTION
    `include "queue_production_witnesses.svh"
`endif
`ifdef QUEUE_COMPACT_PREPARATION
    `include "queue_compact_witnesses.svh"
`endif
    `include "queue_witnesses.svh"
    `include "queue_random.svh"
endclass
