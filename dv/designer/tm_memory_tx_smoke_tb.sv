module tm_memory_tx_smoke_tb;
    import uvm_pkg::*;
    import tm_memory_tx_pkg::*;
    import tm_scheduler_pkg::*;
    import tm_memory_tx_smoke_types::*;
    import tm_memory_tx_smoke_pkg::*;

    tm_memory_tx_smoke_if bus();
    cell_payload_t ram_data;

`ifdef TM_SMOKE_STANDALONE
    queue_binding_t backlog[N_TX][$];
    queue_binding_t [N_TX-1:0][FRAME_SLOTS-1:0] owner;
    slot_index_t [N_TX-1:0] active_index;
    logic [N_TX-1:0][FRAME_SLOTS-1:0] binding_write;
    beat_count_t [N_TX-1:0][FRAME_SLOTS-1:0] beats;
    cell_payload_t ram[N_CELL];
    cell_id_t links[N_CELL];
    cell_payload_t ram_pipeline[MEM_RD_LATENCY];
    logic running;
    queue_binding_t [N_TX-1:0] binding;
    tx_accept_t [N_TX-1:0] accepted;
    cell_lookup_t tx_lookup, abort_lookup;
    cell_id_t tx_next;

    assign bus.owners.running = running;
    assign bus.events.binding = binding;
    assign bus.events.accepted = accepted;
    assign bus.events.tx_lookup = tx_lookup;
    assign bus.events.abort_lookup = abort_lookup;
    assign tx_next = links[tx_lookup.address];
    assign bus.events.tx_next = tx_next;
    assign bus.events.abort_next = links[abort_lookup.address];
    assign ram_data = ram_pipeline[MEM_RD_LATENCY-1];

    always @(posedge bus.clk) begin
        if (!bus.drive.rst_n) begin
            running <= 0;
            owner <= '0;
            active_index <= '0;
            beats <= '0;
            foreach (backlog[lane])
                backlog[lane].delete();
        end else begin
            running <= bus.drive.run_enable && bus.drive.initialized;
            foreach (backlog[lane]) begin
                if (accepted[lane].beat) begin
                    if (accepted[lane].frame_final) begin
                        owner[lane][active_index[lane]].present <= 0;
                        beats[lane][active_index[lane]] <= '0;
                        if (bus.owners.next_owner[lane].present)
                            active_index[lane] <= ~active_index[lane];
                    end else
                        beats[lane][active_index[lane]] <= beats[lane][active_index[lane]] - beat_count_t'(1);
                end
                if (binding[lane].present) begin
                    automatic queue_binding_t committed = backlog[lane].pop_front();
                    for (int slot = 0; slot < FRAME_SLOTS; slot++) begin
                        if (binding_write[lane][slot]) begin
                            owner[lane][slot] <= committed;
                            beats[lane][slot] <= beat_count_t'((int'(committed.metadata.length)+7)/8);
                        end
                    end
                end
            end
            if (running && bus.drive.publication.present)
                backlog[int'(bus.drive.publication.qid)/N_CLASS].push_back(bus.drive.publication);
        end
        if (bus.events.write_command.enable)
            ram[bus.events.write_command.address] <= bus.events.write_command.data;
        if (bus.events.append.enable)
            links[bus.events.append.predecessor] <= bus.events.append.successor;
        if (bus.events.read_command.enable)
            ram_pipeline[0] <= ram[bus.events.read_command.address];
        for (int stage = 1; stage < MEM_RD_LATENCY; stage++)
            ram_pipeline[stage] <= ram_pipeline[stage-1];
    end

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_model
        assign bus.owners.active[lane] = owner[lane][active_index[lane]];
        assign bus.owners.next_owner[lane] = owner[lane][~active_index[lane]];
        assign bus.owners.remaining[lane] = beats[lane][active_index[lane]];
        always_comb begin
            binding[lane] = '0;
            binding_write[lane] = '0;
            if (bus.drive.rst_n && running && backlog[lane].size() != 0 &&
                !bus.owners.next_owner[lane].present &&
                (!bus.owners.active[lane].present || bus.owners.remaining[lane] <= beat_count_t'(16))) begin
                binding[lane] = backlog[lane][0];
                binding_write[lane][!bus.owners.active[lane].present || accepted[lane].frame_final ?
                                    active_index[lane] : ~active_index[lane]] = 1;
            end
        end
    end

    tm_memory_tx #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) controller (
        .clk(bus.clk), .rst_n(bus.drive.rst_n), .initialized(bus.drive.initialized),
        .running, .binding, .active_owner(bus.owners.active),
        .next_owner(bus.owners.next_owner), .active_index, .binding_write, .remaining(bus.owners.remaining),
        .egress_ready(bus.drive.ready), .egress(bus.events.egress), .accept(accepted),
        .committed_write(bus.drive.write_command), .committed_append(bus.drive.append),
        .cleanup_lookup(bus.drive.abort_lookup), .ram_read(bus.events.read_command),
        .ram_write(bus.events.write_command), .ram_data, .link_append(bus.events.append),
        .tx_lookup, .abort_lookup, .tx_next,
        .issue(bus.events.issue), .capture(bus.events.capture), .tx_present(bus.events.tx_present),
        .tx_final(bus.events.tx_final), .tx_cell(bus.events.tx_cell), .tx_qid(bus.events.tx_qid),
        .tx_desc(bus.events.tx_desc)
    );
`else
    queue_schedule_t [N_Q-1:0] queue_config;
    port_schedule_t [N_TX-1:0] port_config;
    assign queue_config = '0;
    for (genvar lane = 0; lane < N_TX; lane++) begin : g_port
        assign port_config[lane] = '{mode: tm_multi_fixed::PACKET_RR, default: '0};
    end
    assign bus.events.tx_next = system.tx_next;

    tm_memory_tx_system #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) system (
        .clk(bus.clk), .rst_n(bus.drive.rst_n), .initialized(bus.drive.initialized),
        .run_enable(bus.drive.run_enable), .queue_config, .port_config, .publication(bus.drive.publication),
        .egress_ready(bus.drive.ready), .egress(bus.events.egress),
        .committed_write(bus.drive.write_command), .committed_append(bus.drive.append),
        .cleanup_lookup(bus.drive.abort_lookup), .cleanup_next(bus.events.abort_next),
        .ram_read(bus.events.read_command), .ram_write(bus.events.write_command), .ram_data,
        .running(bus.owners.running), .binding(bus.events.binding), .active_owner(bus.owners.active),
        .next_owner(bus.owners.next_owner), .remaining(bus.owners.remaining), .accept(bus.events.accepted),
        .issue(bus.events.issue), .capture(bus.events.capture), .link_append(bus.events.append),
        .tx_lookup(bus.events.tx_lookup), .abort_lookup(bus.events.abort_lookup),
        .tx_present(bus.events.tx_present), .tx_final(bus.events.tx_final), .tx_cell(bus.events.tx_cell),
        .tx_qid(bus.events.tx_qid), .tx_desc(bus.events.tx_desc)
    );

    tm_payload_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) payload (
        .clk(bus.clk), .read_command(bus.events.read_command), .write_command(bus.events.write_command),
        .read_data(ram_data)
    );
`endif

    initial begin
        uvm_config_db#(virtual tm_memory_tx_smoke_if)::set(null, "*", "bus", bus);
        run_test("memory_tx_test");
    end
endmodule
