class queue_smoke_test extends uvm_test;
    `uvm_component_utils(queue_smoke_test)
    virtual tm_queue_smoke_if bus;
    queue_monitor monitor;
    queue_scoreboard scoreboard;
    frames_t pending_retire;
    cell_count_t allocated[N_DESC];
    int allocated_cells = 0;
    int driven = 0, stimulus_in = 0, stimulus_out = 0;
    int unsigned prng = 17;
    tm_multi_fixed::epoch_t epoch = 0;
    tm_multi_fixed::frame_sequence_t sequence_number[N_RX];

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        string filename;
        if (!uvm_config_db#(virtual tm_queue_smoke_if)::get(this, "", "bus", bus))
            `uvm_fatal("CONFIG", "Missing driver interface")
        monitor = queue_monitor::type_id::create("monitor", this);
        scoreboard = queue_scoreboard::type_id::create("scoreboard", this);
        void'($value$plusargs("seed=%d", prng));
        if ($value$plusargs("stimulus_out=%s", filename)) begin
            stimulus_out = $fopen(filename, "w");
            if (stimulus_out == 0) `uvm_fatal("REPLAY", "Cannot create stimulus")
        end
        if ($value$plusargs("stimulus_in=%s", filename)) begin
            stimulus_in = $fopen(filename, "r");
            if (stimulus_in == 0) `uvm_fatal("REPLAY", "Cannot open stimulus")
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        monitor.observed.connect(scoreboard.analysis_export);
    endfunction

    function int unsigned draw();
        prng ^= prng << 13;
        prng ^= prng >> 17;
        prng ^= prng << 5;
        return prng;
    endfunction

    function publication_t frame(int descriptor, int q, int length, int ecn);
        int source = descriptor % N_RX;
        publication_t item = '0;
        item.present = 1;
        item.owner = '{
            frame: '{epoch, rx_id_t'(source), sequence_number[source]},
            qid: qid_t'(q), desc: desc_id_t'(descriptor),
            tag_value: q % 2 == 0 ? 16'h005a : 16'(descriptor)
        };
        sequence_number[source]++;
        item.head = cell_id_t'((descriptor + int'(epoch)) % N_CELL);
        item.cells = cell_count_t'((length + 63) / 64);
        item.length = 16'(length);
        item.original_ecn = 2'(ecn);
        item.mark_request = (ecn == 1 || ecn == 2) && length[0];
        return item;
    endfunction

    task drive_edge(drive_t item);
        @(negedge bus.clk);
        bus.pins = item;
        bus.sampling = 1;
        if (stimulus_out != 0) $fdisplay(stimulus_out, "%h", item);
        @(posedge bus.clk);
        driven++;
        pending_retire = '0;
        if (!item.rst_n) begin
            allocated = '{default: '0};
            allocated_cells = 0;
        end else begin
            foreach (item.retire[e]) begin
                if (item.retire[e].present) begin
                    allocated_cells -= int'(allocated[item.retire[e].owner.desc]);
                    allocated[item.retire[e].owner.desc] = '0;
                end
                if (bus.binding[e].present)
                    pending_retire[e] = bus.binding[e];
            end
            if (item.publication.present) begin
                allocated_cells += int'(item.publication.cells);
                allocated[item.publication.owner.desc] = item.publication.cells;
            end
        end
        #2ns;
    endtask

    task step(publication_t publication = '0, logic [N_TX-1:0] select_mask = '0,
              class_id_t [N_TX-1:0] classes = '0);
        drive_t item = '{rst_n: 1, publication: publication, select_head: '0, retire: pending_retire};
        foreach (item.select_head[e])
            item.select_head[e] = '{select_mask[e], classes[e]};
        drive_edge(item);
    endtask

    task reset_epoch();
        drive_edge('0);
        drive_edge('0);
        epoch++;
        sequence_number = '{default: '0};
    endtask

    task drain();
        logic [N_TX-1:0] select_mask;
        class_id_t [N_TX-1:0] classes;
        for (int attempt = 0; attempt <= N_DESC + 1; attempt++) begin
            if (!(|bus.active) && allocated_cells == 0)
                return;
            select_mask = '0;
            classes = '0;
            for (int e = 0; e < N_TX; e++) begin
                for (int c = 0; c < N_CLASS; c++) begin
                    if (bus.active[e * N_CLASS + c]) begin
                        select_mask[e] = 1;
                        classes[e] = class_id_t'(c);
                        break;
                    end
                end
            end
            step('0, select_mask, classes);
        end
        `uvm_fatal("DRAIN", "Driver did not receive all queued and bound frames")
    endtask

    task directed();
        localparam logic [N_TX-1:0] HIGH = N_TX'(1) << (N_TX-1);
        reset_epoch();
        step(frame(0, 0, 60, 1), N_TX'(1));                 // Empty selection on publication.
        step(frame(1, 0, 65, 2), N_TX'(1));                 // Exchange the singleton.
        step(frame(N_DESC-1, (N_TX-1)*N_CLASS, 62, 3));
        step(frame(2, 0, 63, 0));                           // Stall with a valid old head.
        step(frame(3, 0, 64, 3), HIGH | N_TX'(1));           // Refill and append at the old tail.
        reset_epoch();                                      // Flush queued and TX ownership.
        step(frame(0, 0, 61, 0));
        step(frame(N_DESC-1, (N_TX-1)*N_CLASS, 65, 2));
        step('0, HIGH);
        drain();

        // Every lane binds on the same edge, using independently chosen classes.
        for (int e = 0; e < N_TX; e++)
            step(frame(e, e*N_CLASS + e, 60 + e, e));
        begin
            class_id_t [N_TX-1:0] classes;
            foreach (classes[e]) classes[e] = class_id_t'(e);
            step('0, '1, classes);
        end
        drain();

        // All but one descriptor are queued. The separately held publication trades places.
        for (int d = 0; d < N_DESC-1; d++)
            step(frame(d, 0, 60 + d % 5, d % 4));
        step(frame(N_DESC-1, 0, 64, 1), N_TX'(1));
        drain();
    endtask

    task random_edges();
        logic [N_TX-1:0] select_mask;
        class_id_t [N_TX-1:0] classes;
        publication_t publication;
        int descriptor, length, max_length, q, ecn;
        for (int edge_number = 0; edge_number < 768; edge_number++) begin
            select_mask = N_TX'(draw());
            foreach (classes[e]) classes[e] = class_id_t'(draw());
            publication = '0;
            if ((draw() % 4) != 0 && allocated_cells < N_CELL) begin
                descriptor = int'(draw() % N_DESC);
                max_length = (N_CELL - allocated_cells) * 64;
                if (max_length > MAX_FRAME_BYTES) max_length = MAX_FRAME_BYTES;
                length = 60 + int'(draw() % (max_length - 59));
                q = int'(draw() % N_Q);
                ecn = int'(draw() % 4);
                for (int offset = 0; offset < N_DESC; offset++) begin
                    if (allocated[descriptor] == '0) begin
                        publication = frame(descriptor, q, length, ecn);
                        break;
                    end
                    descriptor = (descriptor + 1) % N_DESC;
                end
            end
            step(publication, select_mask, classes);
        end
        drain();
    endtask

    task illegal_publication(string probe);
        publication_t item;
        reset_epoch();
        step(frame(0, 0, 60, 0));
        item = frame(probe == "duplicate" ? 0 : 1, 0, 61, 0);
        if (probe == "fields")
            item.cells = '0;
        step(item);
        `uvm_fatal("MISSING_ASSERTION", probe)
    endtask

    task run_phase(uvm_phase phase);
        drive_t item;
        string probe;
        phase.raise_objection(this);
        if ($value$plusargs("probe=%s", probe))
            illegal_publication(probe);
        if (stimulus_in != 0) begin
            while ($fscanf(stimulus_in, "%h", item) == 1)
                drive_edge(item);
            if (!$feof(stimulus_in)) `uvm_fatal("REPLAY", "Malformed replay stimulus")
            $fclose(stimulus_in);
        end else begin
            directed();
            if (!$test$plusargs("directed_only"))
                random_edges();
        end
        if (stimulus_out != 0) $fclose(stimulus_out);
        scoreboard.finish(driven);
        phase.drop_objection(this);
    endtask
endclass
