class memory_tx_test extends uvm_test;
    `uvm_component_utils(memory_tx_test)

    virtual tm_memory_tx_smoke_if bus;
    memory_tx_monitor monitor;
    memory_tx_scoreboard scoreboard;
    drive_t drive;
    bit [N_CELL-1:0] cells_live;
    bit [N_DESC-1:0] desc_live;
    int unsigned random_state, serial_number, random_edges;
    int stimulus_in, stimulus_out;
    string probe, neighbor, path;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        monitor = memory_tx_monitor::type_id::create("monitor", this);
        scoreboard = memory_tx_scoreboard::type_id::create("scoreboard", this);
        if (!uvm_config_db#(virtual tm_memory_tx_smoke_if)::get(this, "", "bus", bus))
            `uvm_fatal("CONFIG", "Driver interface unavailable")
    endfunction

    function void connect_phase(uvm_phase phase);
        monitor.checked_edges.connect(scoreboard.analysis_export);
    endfunction

    function int unsigned draw();
        random_state ^= random_state << 13;
        random_state ^= random_state >> 17;
        random_state ^= random_state << 5;
        return random_state;
    endfunction

    task tick();
        drive_t recorded;
        @(negedge bus.clk);
        if (stimulus_out != 0)
            $fdisplay(stimulus_out, "%h", drive);
        if (stimulus_in != 0) begin
            if ($fscanf(stimulus_in, "%h\n", recorded) != 1 || recorded !== drive)
                `uvm_fatal("REPLAY", "Generated stimulus differs from recorded input")
            bus.drive = recorded;
        end else
            bus.drive = drive;
        bus.sampling = 1;
        #1ns;
        if (!drive.rst_n) begin
            if (bus.events.read_command.enable || bus.events.write_command.enable ||
                bus.events.capture.enable || bus.events.tx_present != '0 || bus.events.tx_final != '0)
                `uvm_fatal("RESET", "Committing controls remained active before the first reset edge")
            foreach (bus.events.egress[lane])
                if (bus.events.egress[lane].valid)
                    `uvm_fatal("RESET", "Egress remained valid before the first reset edge")
        end
        @(posedge bus.clk);
        if (drive.random_work)
            random_edges++;
        foreach (bus.events.tx_present[lane]) begin
            if (bus.events.tx_present[lane]) begin
                if (!cells_live[bus.events.tx_cell[lane]])
                    `uvm_fatal("ALLOCATOR", "Cell returned twice or without allocation")
                cells_live[bus.events.tx_cell[lane]] = 0;
                if (bus.events.tx_final[lane]) begin
                    if (!desc_live[bus.events.tx_desc[lane]])
                        `uvm_fatal("ALLOCATOR", "Descriptor returned twice or without allocation")
                    desc_live[bus.events.tx_desc[lane]] = 0;
                end
            end
        end
        #2ns;
    endtask

    task wait_edges(int count);
        repeat (count)
            tick();
    endtask

    task reset_and_start();
        drive = '0;
        cells_live = '0;
        desc_live = '0;
        wait_edges(2);
        drive.rst_n = 1;
        tick();
        drive.initialized = 1;
        drive.run_enable = 1;
        wait_edges(2);
    endtask

    task drain();
        // All live cells can be queued on one lane. Budget their serialized
        // beats and read service, plus binding time for every descriptor.
        int budget = N_CELL * (CELL_W/DATA_W + N_TX + MEM_RD_LATENCY) + 4*N_DESC;
        drive.ready = '1;
        for (int wait_edge = 0; wait_edge < budget && desc_live != '0; wait_edge++)
            tick();
        if (desc_live != '0 || cells_live != '0)
            `uvm_fatal("DRAIN", $sformatf("After %0d edges, %0d cells and %0d descriptors remain",
                budget, $countones(cells_live), $countones(desc_live)))
        wait_edges(4);
    endtask

    function cell_payload_t make_data(int cell_number);
        cell_payload_t bytes;
        for (int position = 0; position < 64; position++)
            bytes[8*position+:8] = 8'(serial_number*19 + cell_number*71 + position*13);
        return bytes;
    endfunction

    task write_cell(int address, int number, int predecessor = -1);
        drive.write_command = '{1, cell_id_t'(address), make_data(number)};
        if (predecessor >= 0)
            drive.append = '{1, cell_id_t'(predecessor), cell_id_t'(address)};
        tick();
        drive.write_command = '0;
        drive.append = '0;
    endtask

    task send_frame(int lane, int length, int head = -1, int second = -1, bit random_cells = 0);
        queue_publication_t publish;
        int descriptor = -1;
        int count = (length + 63) / 64;
        int cursor = random_cells ? int'(draw() % N_CELL) : 0;
        int predecessor = -1;

        for (int id = 0; id < N_DESC; id++) begin
            if (!desc_live[id]) begin
                descriptor = id;
                break;
            end
        end
        if (descriptor < 0 || N_CELL - $countones(cells_live) < count)
            `uvm_fatal("ALLOCATOR", "Stimulus tried to overcommit modeled pools")
        desc_live[descriptor] = 1;
        serial_number++;
        publish = '{present: 1, qid: qid_t'(lane*N_CLASS + int'(serial_number % 4)),
            desc: desc_id_t'(descriptor), metadata: '{source: rx_id_t'(serial_number),
            tag_value: 16'(serial_number % 7), first_cell: '0, cells: cell_count_t'(count),
            length: 16'(length), original_ecn: 2'(serial_number), mark_request: serial_number[0] ^ serial_number[1]}};
        for (int cell_number = 0; cell_number < count; cell_number++) begin
            int address = -1;
            if (cell_number == 0 && head >= 0)
                address = head;
            else if (cell_number == 1 && second >= 0)
                address = second;
            else begin
                for (int rank = 0; rank < N_CELL; rank++) begin
                    int candidate = (cursor + 3*rank) % N_CELL;
                    if (!cells_live[candidate]) begin
                        address = candidate;
                        break;
                    end
                end
            end
            if (address < 0 || cells_live[address])
                `uvm_fatal("ALLOCATOR", "Stimulus attempted premature cell reuse")
            cells_live[address] = 1;
            if (cell_number == 0)
                publish.metadata.first_cell = cell_id_t'(address);
            write_cell(address, cell_number, predecessor);
            predecessor = address;
            cursor = (address + 3) % N_CELL;
        end
        drive.publication = publish;
        tick();
        drive.publication = '0;
    endtask

    task wait_for_read();
        for (int wait_edge = 0; wait_edge < 100; wait_edge++) begin
            if (bus.events.read_command.enable)
                return;
            tick();
        end
        `uvm_fatal("DRIVER", "Read window did not open")
    endtask

    task wait_for_offer(int lane);
        for (int wait_edge = 0; wait_edge < 100; wait_edge++) begin
            if (bus.events.egress[lane].valid)
                return;
            tick();
        end
        `uvm_fatal("DRIVER", "Offer did not arrive")
    endtask

    task directed();
        reset_and_start();
        write_cell(6, 0);
        write_cell(7, 1, 6);
        write_cell(4, 0);
        send_frame(0, 65, 0, N_CELL-1);
        wait_for_read();
        begin
            int address = probe == "ram_collision" ? int'(bus.events.read_command.address) : 2;
            drive.abort_lookup = '{1, cell_id_t'(6)};
            write_cell(address, 2, probe == "bad_append" ? address : 4);
            drive.abort_lookup = '0;
        end
        if (probe != "" || neighbor != "") begin
            drain();
            return;
        end
        wait_edges(6);
        drain();

        for (int length = 66; length <= 72; length++) begin
            send_frame(0, length);
            drain();
        end
        send_frame(0, MAX_FRAME_BYTES);
        drain();

        // Align the last beats on every physical lane, then release them together.
        drive.ready = '0;
        foreach (drive.ready[lane])
            send_frame(lane, lane == 0 ? 64 : 60);
        for (int cycle = 0; cycle < 100; cycle++) begin
            bit all_last = 1;
            foreach (drive.ready[lane]) begin
                bit final_offer = bus.events.egress[lane].valid && bus.events.egress[lane].beat.last;
                drive.ready[lane] = !final_offer;
                all_last &= final_offer;
            end
            if (all_last)
                break;
            tick();
        end
        wait_edges(4);
        drain();

        // One accepted beat of a 129-byte frame opens the lookahead window
        // without releasing a cell. A second three-cell frame fills its ring.
        drive.ready = '0;
        send_frame(0, 129);
        send_frame(0, 129);
        send_frame(1, 64);
        wait_for_offer(0);
        drive.ready[0] = 1;
        tick();
        drive.ready[0] = 0;
        wait_edges(20);
        drive.ready[1] = 1;
        wait_edges(16);
        drain();

        drive.ready = '0;
        send_frame(0, 64, 0);
        wait_for_read();
        tick();
        reset_and_start();
        send_frame(0, 60, 0);
        drain();

        drive.run_enable = 0;
        wait_edges(3);
        drive.run_enable = 1;
        wait_edges(3);
    endtask

    task service();
        drive.ready = '0;
        for (int round = 0; round < 2; round++)
            for (int lane = 0; lane < N_TX; lane++)
                send_frame(lane, 129);
        wait_edges(20);
        drive.ready = '1;
        drive.service = 1;
        for (int frame = 0; frame < 96; frame++) begin
            while (N_CELL - $countones(cells_live) < 3 || &desc_live)
                tick();
            send_frame(frame % N_TX, 129);
        end
        drive.service = 0;
        drain();
    endtask

    task randomized();
        drive.random_work = 1;
        while (random_edges < 2048) begin
            int lane = int'(draw() % N_TX);
            int length = 60 + int'(draw() % (MAX_FRAME_BYTES-59));
            drive.ready = N_TX'(draw() | draw());
            if (N_CELL - $countones(cells_live) >= (length+63)/64 && !(&desc_live))
                send_frame(lane, length, -1, -1, 1);
            else
                tick();
        end
        drive.random_work = 0;
        drain();
    endtask

    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        random_state = 17;
        void'($value$plusargs("seed=%d", random_state));
        void'($value$plusargs("probe=%s", probe));
        void'($value$plusargs("neighbor=%s", neighbor));
        if ($value$plusargs("stimulus_in=%s", path)) begin
            stimulus_in = $fopen(path, "r");
            if (stimulus_in == 0)
                `uvm_fatal("REPLAY", "Cannot open recorded stimulus")
        end
        if ($value$plusargs("stimulus_out=%s", path)) begin
            stimulus_out = $fopen(path, "w");
            if (stimulus_out == 0)
                `uvm_fatal("REPLAY", "Cannot record stimulus")
        end

        directed();
        if (probe == "" && neighbor == "") begin
            service();
            randomized();
            scoreboard.model.finish_checks();
        end
        if (stimulus_in != 0) begin
            drive_t extra;
            if ($fscanf(stimulus_in, "%h\n", extra) == 1)
                `uvm_fatal("REPLAY", "Unread stimulus at completion")
            $fclose(stimulus_in);
        end
        if (stimulus_out != 0)
            $fclose(stimulus_out);
        `uvm_info("DONE", "MEMORY_TX_SMOKE_COMPLETE", UVM_NONE)
        phase.drop_objection(this);
    endtask
endclass
