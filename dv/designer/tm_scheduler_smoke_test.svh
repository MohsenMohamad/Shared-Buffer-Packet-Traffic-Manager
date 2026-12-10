class scheduler_smoke_test extends uvm_test;
    `uvm_component_utils(scheduler_smoke_test)
    virtual tm_scheduler_smoke_if bus;
    scheduler_monitor monitor;
    scheduler_scoreboard scoreboard;
    drive_t controls;
    int cells_owned[N_DESC];
    int used_cells, driven, stimulus_in, stimulus_out;
    int unsigned rng = 17;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        string path;
        if (!uvm_config_db#(virtual tm_scheduler_smoke_if)::get(this, "", "bus", bus))
            `uvm_fatal("CONFIG", "Missing scheduler driver interface")
        monitor = scheduler_monitor::type_id::create("monitor", this);
        scoreboard = scheduler_scoreboard::type_id::create("scoreboard", this);
        void'($value$plusargs("seed=%d", rng));
        if ($value$plusargs("stimulus_out=%s", path)) begin
            stimulus_out = $fopen(path, "w");
            if (stimulus_out == 0)
                `uvm_fatal("REPLAY", "Cannot write stimulus")
        end
        if ($value$plusargs("stimulus_in=%s", path)) begin
            stimulus_in = $fopen(path, "r");
            if (stimulus_in == 0)
                `uvm_fatal("REPLAY", "Cannot read stimulus")
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        monitor.observed.connect(scoreboard.analysis_export);
    endfunction

    function int unsigned draw();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    function int free_descriptor();
        foreach (cells_owned[d])
            if (cells_owned[d] == 0)
                return d;
        return -1;
    endfunction

    function bit room_for(int length);
        return free_descriptor() >= 0 && used_cells + (length + 63)/64 <= N_CELL;
    endfunction

    function queue_publication_t frame(int q, int length);
        int descriptor = free_descriptor();
        if (!room_for(length))
            `uvm_fatal("STIMULUS", "Publication exceeds available descriptor or cell credit")
        return '{
            present: 1, qid: qid_t'(q), desc: desc_id_t'(descriptor),
            metadata: '{
                source: rx_id_t'(descriptor % N_RX), tag_value: 16'h004d,
                first_cell: cell_id_t'(descriptor), cells: cell_count_t'((length + 63)/64),
                length: frame_length_t'(length), original_ecn: 2'b10, mark_request: length[0]
            }
        };
    endfunction

    task drive(drive_t item);
        @(negedge bus.clk);
        bus.pins = item;
        bus.sampling = 1;
        if (stimulus_out != 0)
            $fdisplay(stimulus_out, "%h", item);
        @(posedge bus.clk);
        driven++;
        if (!item.rst_n) begin
            cells_owned = '{default: 0};
            used_cells = 0;
        end else begin
            if (item.publication.present && bus.state.running) begin
                cells_owned[item.publication.desc] = int'(item.publication.metadata.cells);
                used_cells += int'(item.publication.metadata.cells);
            end
            foreach (item.accept[e]) begin
                if (item.accept[e].beat && item.accept[e].frame_final && bus.state.active_owner[e].present) begin
                    desc_id_t desc = bus.state.active_owner[e].desc;
                    used_cells -= cells_owned[desc];
                    cells_owned[desc] = 0;
                end
            end
        end
        #2ns;
    endtask

    task step(queue_publication_t publication = '0, bit [N_TX-1:0] sink = '0);
        drive_t item = controls;
        item.publication = publication;
        foreach (item.accept[e]) begin
            item.accept[e].beat = sink[e] && bus.state.active_owner[e].present;
            item.accept[e].frame_final = item.accept[e].beat && bus.state.remaining[e] == 1;
        end
        drive(item);
    endtask

    task reset_component(schedule_mode_t mode = PACKET_RR);
        controls = '0;
        foreach (controls.queue_config[q])
            controls.queue_config[q].quantum = quantum_t'(MAX_FRAME_BYTES);
        foreach (controls.port_config[e])
            controls.port_config[e].mode = mode;
        repeat (2)
            step();
        controls.rst_n = 1;
        step();
    endtask

    task start();
        controls.run_enable = 1;
        step();
    endtask

    task drain(int limit = 4096);
        for (int i = 0; i < limit; i++) begin
            if (used_cells == 0)
                return;
            step('0, '1);
        end
        `uvm_fatal("DRAIN", "Driver did not observe complete retirement")
    endtask

    task synchronized_lanes();
        reset_component();
        start();
        for (int e = 0; e < N_TX; e++)
            step(frame(e*N_CLASS, 136));
        step();
        for (int e = 0; e < N_TX; e++)
            step(frame(e*N_CLASS + N_CLASS-1, 60));
        step('0, '1);
        step();
        step(frame(1, 61), N_TX'(1));
        repeat (19)
            step('0, N_TX'(1));
        drain();
    endtask

    task strict_priority();
        for (int arrival = 0; arrival < 3; arrival++) begin
            reset_component(STRICT_DRR);
            controls.port_config[0].strict_class = 3;
            start();
            step(frame(0, 136));
            step(frame(1, 60));
            if (arrival == 0) begin
                repeat (3)
                    step(frame(3, 60));
            end
            step('0, N_TX'(1));
            if (arrival == 1)
                step(frame(3, 60));
            else
                step();
            if (arrival == 2)
                step(frame(3, 60));
            drain();
        end

        reset_component(STRICT_DRR);
        controls.port_config[0].strict_class = 3;
        controls.queue_config[3].bucket = '{1'b1, 20'h04000, 16'(MAX_FRAME_BYTES)};
        start();
        step(frame(3, MAX_FRAME_BYTES));
        // The successor still needs more credit than the bucket can refill
        // before the maximum-length active frame reaches its binding window.
        step(frame(3, 65));
        step(frame(1, 60));
        drain();
    endtask

    task cursor_and_credit();
        reset_component();
        start();
        step(frame(3, 60));
        step();
        repeat (6)
            step('0, N_TX'(1));
        step(frame(1, 60), N_TX'(1));
        step('0, N_TX'(1));
        drain();
        controls.run_enable = 0;
        step();
        controls.port_config[0].mode = PURE_DRR;
        controls.queue_config[1].quantum = 64;
        controls.queue_config[2].quantum = 128;
        step();
        start();
        step(frame(1, 64));
        step(frame(1, 65));
        drain();
        step(frame(2, 60));
        step(frame(2, 65));
        drain();
    endtask

    task maximum_credit();
        int budget = MAX_QUANTUM - (MAX_FRAME_BYTES - 1);
        reset_component(PURE_DRR);
        controls.queue_config[0].quantum = quantum_t'(MAX_QUANTUM);
        start();
        while (budget > 0) begin
            int length = budget > MAX_FRAME_BYTES ? MAX_FRAME_BYTES : budget;
            while (!room_for(length))
                step('0, '1);
            step(frame(0, length), '1);
            budget -= length;
        end
        while (!room_for(MAX_FRAME_BYTES))
            step('0, '1);
        step(frame(0, MAX_FRAME_BYTES), '1);
        drain();
    endtask

    task fractions();
        bucket_config_t slow = '{1'b1, 20'h04000, 16'(MAX_FRAME_BYTES)};
        for (int limit = 1; limit <= 3; limit++) begin
            reset_component();
            if (limit[0])
                controls.queue_config[0].bucket = slow;
            if (limit[1])
                controls.port_config[0].bucket = slow;
            controls.queue_config[1].bucket = '{1'b1, 20'h80000, 16'hffff};
            start();
            step(frame(0, MAX_FRAME_BYTES));
            step(frame(0, 65));
            drain();
        end
    endtask

    task parked_visits();
        bucket_config_t slow = '{1'b1, 20'h04000, 16'(MAX_FRAME_BYTES)};
        for (int extra = 64; extra <= 65; extra++) begin
            reset_component(PURE_DRR);
            controls.queue_config[0].quantum = quantum_t'(MAX_FRAME_BYTES + extra);
            controls.queue_config[0].bucket = slow;
            start();
            step(frame(0, MAX_FRAME_BYTES));
            step(frame(0, 65));
            drain();
        end

        reset_component();
        controls.port_config[1].mode = PURE_DRR;
        controls.queue_config[N_CLASS].quantum = quantum_t'(MAX_FRAME_BYTES + 65);
        controls.queue_config[N_CLASS].bucket = slow;
        start();
        step(frame(0, 60));
        step(frame(1, 60));
        step(frame(N_CLASS, MAX_FRAME_BYTES));
        step(frame(N_CLASS, 65));
        repeat (MAX_FRAME_BYTES/8 - 16)
            step('0, N_TX'(2));
        step();
        reset_component();
        start();
        step(frame(N_CLASS, 65));
        drain();
    endtask

    typedef enum {NO_PEER, WRAP_PARKED, CLOSED_NEIGHBOR, RETAIN_PEER, SHORT_PEER} peer_case_t;

    task parking_peers(peer_case_t scenario);
        int peer = scenario == CLOSED_NEIGHBOR ? 2 : 3;
        reset_component(PURE_DRR);
        controls.queue_config[0] = '{quantum_t'(MAX_QUANTUM),
                                     '{1'b1, 20'h10000, 16'(MAX_FRAME_BYTES)}};
        if (scenario == SHORT_PEER)
            controls.queue_config[peer].quantum = 64;
        start();
        step(frame(0, MAX_FRAME_BYTES));
        step(frame(0, MAX_FRAME_BYTES));
        if (scenario != NO_PEER)
            step(frame(peer, scenario == SHORT_PEER ? 65 : 60));
        if (scenario == RETAIN_PEER)
            step(frame(peer, 60));

        repeat (MAX_FRAME_BYTES/8 - 16)
            step('0, N_TX'(1));
        step();
        if (scenario == RETAIN_PEER) begin
            // The old visit is parked while its examined peer is current.
            reset_component();
            return;
        end
        repeat (16)
            step('0, N_TX'(1));
        repeat (3)
            step();
        drain();
    endtask

    task crossing_visits(bit competing_publication);
        // The second bucket is debited later. Shorten its second head by
        // the same number of refill edges so both heads become eligible together.
        int later_debit = MAX_FRAME_BYTES/8 - 13;
        reset_component(PURE_DRR);
        for (int q = 0; q < 2; q++)
            controls.queue_config[q] = '{quantum_t'(MAX_QUANTUM),
                                         '{1'b1, 20'h10000, 16'(MAX_FRAME_BYTES)}};
        start();
        step(frame(0, MAX_FRAME_BYTES));
        step(frame(0, MAX_FRAME_BYTES));
        step(frame(1, MAX_FRAME_BYTES));
        step(frame(1, MAX_FRAME_BYTES - later_debit));
        repeat (MAX_FRAME_BYTES/8 - 16)
            step('0, N_TX'(1));
        step();
        repeat (MAX_FRAME_BYTES/8 + 16)
            step('0, N_TX'(1));
        for (int tick = 0; tick < MAX_FRAME_BYTES; tick++) begin
            if (bus.state.queue_balance[0] >= (balance_t'(MAX_FRAME_BYTES-1) << 16))
                break;
            step();
        end
        if (competing_publication) begin
            // Visible on the edge when both parked heads first fit.
            step(frame(2, 60));
        end else begin
            step();
            // The resumed singleton exchanges with this new frame.
            step(frame(0, MAX_FRAME_BYTES));
        end
        drain();
    endtask

    task strict_interrupts_visit();
        reset_component(STRICT_DRR);
        controls.port_config[0].strict_class = 3;
        controls.queue_config[0].quantum = quantum_t'(MAX_FRAME_BYTES + 60);
        controls.queue_config[3].bucket = '{1'b1, 20'h04000, 16'(MAX_FRAME_BYTES)};
        start();
        step(frame(0, MAX_FRAME_BYTES));
        step(frame(0, 60));
        step(frame(3, MAX_FRAME_BYTES));
        step(frame(3, 65));
        drain();
    endtask

    task independent_visit_updates();
        reset_component(PURE_DRR);
        controls.queue_config[0].quantum = 272;
        controls.queue_config[N_CLASS].quantum = 272;
        start();
        step(frame(3, 60));                         // Class 3 wraps onto closed class 0.
        drain();
        step(frame(0, 136));
        step(frame(0, 136));
        step(frame(N_CLASS, 136));
        step(frame(N_CLASS, 136));
        step('0, N_TX'(3));
        step(frame(N_CLASS, 60));                    // Egress 0 closes, egress 1 retains.
        step();                                      // Both egresses have full slots.
        drain();
    endtask

    task visit_transitions();
        parking_peers(NO_PEER);
        parking_peers(WRAP_PARKED);
        parking_peers(CLOSED_NEIGHBOR);
        parking_peers(RETAIN_PEER);
        parking_peers(SHORT_PEER);
        crossing_visits(0);
        crossing_visits(1);
        strict_interrupts_visit();
        independent_visit_updates();
    endtask

    task service();
        int next_queue = 0;
        reset_component();
        start();
        controls.service = 1;
        repeat (320) begin
            if (room_for(64)) begin
                int q = (next_queue % N_TX)*N_CLASS + next_queue / N_TX;
                step(frame(q, 64), '1);
                next_queue = (next_queue + 1) % N_Q;
            end else
                step('0, '1);
        end
        drain();
        controls.service = 0;
    endtask

    task random_work();
        reset_component();
        foreach (controls.port_config[e]) begin
            controls.port_config[e].mode = schedule_mode_t'(draw() % 3);
            controls.port_config[e].strict_class = class_id_t'(draw());
            controls.port_config[e].bucket = '{1'(draw()), 20'h40000, 16'(MAX_FRAME_BYTES)};
        end
        foreach (controls.queue_config[q]) begin
            controls.queue_config[q].quantum = quantum_t'(64 + draw() % 193);
            controls.queue_config[q].bucket = '{1'(draw()), 20'h20000, 16'(MAX_FRAME_BYTES)};
        end
        start();
        controls.random_work = 1;
        repeat (1024) begin
            int length = 60 + int'(draw() % (MAX_FRAME_BYTES - 59));
            bit [N_TX-1:0] sink = N_TX'(draw() | draw());
            if (room_for(length) && draw() % 4 != 0)
                step(frame(int'(draw() % N_Q), length), sink);
            else
                step('0, sink);
        end
        controls.random_work = 0;
        // Budget a full profile of resident bytes at the configured minimum
        // rate of two bytes per edge, plus serialization and visit startup.
        drain(64*N_CELL + 4*N_DESC);
    endtask

    task assertion_stimulus(string probe, bit legal);
        drive_t item;
        reset_component();
        start();
        if (probe != "empty_beat") begin
            step(frame(0, 65));
            step();
        end
        if (legal) begin
            // Use the same starting state and perform the corresponding legal action.
            drain();
            if (probe == "busy_disable")
                controls.run_enable = 0;
            step();
            return;
        end
        item = controls;
        case (probe)
            "empty_beat": item.accept[0] = '{1'b1, 1'b0};
            "early_final": item.accept[0] = '{1'b1, 1'b1};
            "busy_disable": item.run_enable = 0;
            default: `uvm_fatal("CONFIG", {"Unknown probe ", probe})
        endcase
        drive(item);
        `uvm_fatal("MISSING_ASSERTION", probe)
    endtask

    task run_phase(uvm_phase phase);
        drive_t item;
        string probe;
        bit directed_only = $test$plusargs("directed_only");
        bit neighbor = $value$plusargs("neighbor=%s", probe);
        phase.raise_objection(this);
        if (neighbor)
            assertion_stimulus(probe, 1);
        else if ($value$plusargs("probe=%s", probe))
            assertion_stimulus(probe, 0);
        else if (stimulus_in != 0) begin
            while ($fscanf(stimulus_in, "%h", item) == 1)
                drive(item);
            if (!$feof(stimulus_in))
                `uvm_fatal("REPLAY", "Malformed replay stimulus")
            $fclose(stimulus_in);
        end else begin
            synchronized_lanes();
            strict_priority();
            cursor_and_credit();
            maximum_credit();
            fractions();
            parked_visits();
            visit_transitions();
            service();
            if (!directed_only)
                random_work();
        end
        if (stimulus_out != 0)
            $fclose(stimulus_out);
        scoreboard.finish(driven, directed_only, neighbor);
        phase.drop_objection(this);
    endtask
endclass
