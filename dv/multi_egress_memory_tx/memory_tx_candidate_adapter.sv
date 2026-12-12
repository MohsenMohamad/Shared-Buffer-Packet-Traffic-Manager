// Port translations contain no reference model state. Slot probes retain
// individual enables even when several physical writes share an edge.
module memory_tx_candidate_adapter #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
    ,
`define TM_MULTI_ANSI_TYPES
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(memory_tx_bus bus);
    import memory_tx_model_pkg::binding_t;
    import memory_tx_model_pkg::offer_t;
    import memory_tx_model_pkg::slot_state_t;
    import memory_tx_model_pkg::MAX_PORTS;
    import memory_tx_model_pkg::SLOT_COUNT;
    import memory_tx_observation_pkg::write_fault_t;
    import memory_tx_observation_pkg::WRITE_ADDRESS_FAULT;
    import memory_tx_observation_pkg::WRITE_BYTE_FAULT;

    queue_binding_t [N_TX-1:0] binding, active_owner, next_owner;
    tm_scheduler_pkg::slot_index_t [N_TX-1:0] active_index;
    logic [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] binding_write;
    beat_count_t [N_TX-1:0] remaining;
    egress_t [N_TX-1:0] egress;
    tm_scheduler_pkg::tx_accept_t [N_TX-1:0] accept;
    payload_read_t ram_read;
    payload_write_t committed_write, ram_write;
    cell_append_t committed_append, link_append;
    cell_lookup_t cleanup_lookup, tx_lookup, abort_lookup;
    cell_id_t tx_next, cleanup_next;
    tx_issue_t issue;
    tx_capture_t capture;
    logic [N_TX-1:0] tx_present, tx_final;
    cell_id_t [N_TX-1:0] tx_cell;
    qid_t [N_TX-1:0] tx_qid;
    desc_id_t [N_TX-1:0] tx_desc;
    cell_id_t links[N_CELL];

    function automatic queue_binding_t queue_record(binding_t record);
        if (!record.present) return '0;
        return '{1'b1, qid_t'({record.metadata.egress_id, record.metadata.traffic_class}),
            desc_id_t'(record.desc), '{rx_id_t'(record.metadata.ingress_id),
                record.metadata.tag_value, cell_id_t'(record.first_cell),
                cell_count_t'(record.cells), record.metadata.length,
                record.metadata.original_ecn, record.metadata.mark_request}};
    endfunction

    function automatic binding_t observed_binding(queue_binding_t record);
        if (!record.present) return '0;
        return '{1'b1, 8'(record.desc), 10'(record.metadata.first_cell),
            5'(record.metadata.cells), '{2'(record.metadata.source),
                2'(record.qid >> 2), 2'(record.qid), record.metadata.length,
                record.metadata.tag_value, record.metadata.original_ecn, record.metadata.mark_request}};
    endfunction

    function automatic offer_t observed_offer(egress_t record);
        // The packet interface defines record contents only while valid.
        if (!record.valid) return '0;
        return '{record.valid, record.beat.data, record.beat.keep, record.beat.last,
            '{2'(record.source), 2'(record.destination), record.traffic_class,
              record.length, record.tag_value, record.original_ecn, record.mark_request}};
    endfunction

    always_ff @(posedge bus.clk) begin
        if (link_append.enable) links[link_append.predecessor] <= link_append.successor;
    end
    assign tx_next = links[tx_lookup.address];
    assign cleanup_next = links[abort_lookup.address];

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_caller
        // This scheduler substitute follows the directed or randomized caller
        // and commits its role changes from the controller's feedback pins.
        assign binding[lane] = bus.reset_n && bus.initialized && bus.running ?
                                queue_record(bus.bindings[lane]) : '0;
        for (genvar slot = 0; slot < tm_scheduler_pkg::FRAME_SLOTS; slot++) begin : g_write
            assign binding_write[lane][slot] = binding[lane].present &&
                slot == (int'(active_index[lane]) ^ int'(active_owner[lane].present));
        end

        always_ff @(posedge bus.clk or negedge bus.reset_n) begin
            if (!bus.reset_n) begin
                active_owner[lane] <= '0;
                next_owner[lane] <= '0;
                active_index[lane] <= '0;
                remaining[lane] <= '0;
            end else if (accept[lane].frame_final) begin
                if (next_owner[lane].present) begin
                    active_owner[lane] <= next_owner[lane];
                    remaining[lane] <= beat_count_t'((int'(next_owner[lane].metadata.length)+7)/8);
                    next_owner[lane] <= '0;
                    active_index[lane] <= ~active_index[lane];
                end else begin
                    active_owner[lane] <= binding[lane];
                    remaining[lane] <= beat_count_t'((int'(binding[lane].metadata.length)+7)/8);
                    if (binding[lane].present) active_index[lane] <= ~active_index[lane];
                end
            end else begin
                if (accept[lane].beat) remaining[lane] <= remaining[lane] - 1'b1;
                if (binding[lane].present) begin
                    if (active_owner[lane].present) next_owner[lane] <= binding[lane];
                    else begin
                        active_owner[lane] <= binding[lane];
                        remaining[lane] <= beat_count_t'((int'(binding[lane].metadata.length)+7)/8);
                    end
                end
            end
        end
    end

    assign committed_write = '{bus.write_cell.present, cell_id_t'(bus.write_cell.address) ^
        cell_id_t'(bus.write_fault == WRITE_ADDRESS_FAULT),
        bus.write_cell.data ^ cell_payload_t'(bus.write_fault == WRITE_BYTE_FAULT)};
    assign committed_append = '{bus.write_cell.present && bus.write_cell.append,
        cell_id_t'(bus.write_cell.predecessor), cell_id_t'(bus.write_cell.address)};
    assign cleanup_lookup = '{bus.abort_request.present, cell_id_t'(bus.abort_request.address)};

    tm_memory_tx #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) controller (
        .clk(bus.clk), .rst_n(bus.reset_n), .initialized(bus.initialized), .running(bus.running),
        .binding, .active_owner, .next_owner, .active_index, .binding_write, .remaining,
        .egress_ready(bus.ready[N_TX-1:0]), .egress, .accept,
        .committed_write, .committed_append, .cleanup_lookup, .ram_read, .ram_write,
        .ram_data(bus.ram_read_data), .link_append, .tx_lookup, .abort_lookup, .tx_next,
        .issue, .capture, .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc
    );

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_observe
        for (genvar slot = 0; slot < SLOT_COUNT; slot++) begin : g_slot
            assign bus.physical_slots[lane][slot] = '{
                connected: 1'b1,
                reserve: controller.g_tx[lane].slots.g_slot[slot].reserve_here,
                capture: controller.g_tx[lane].slots.g_slot[slot].capture_here,
                retire: controller.g_tx[lane].slots.g_slot[slot].retire_here,
                before_edge: '{
                    state: slot_state_t'(controller.g_tx[lane].slots.state[slot]),
                    desc: 8'(controller.g_tx[lane].slots.cell_ref[slot].desc),
                    address: 10'(controller.g_tx[lane].slots.cell_ref[slot].address),
                    position: 5'(controller.g_tx[lane].slots.cell_ref[slot].position),
                    data: controller.g_tx[lane].slots.payload[slot]
                },
                after_edge: '0,
                reservation: '{
                    state: memory_tx_model_pkg::FREE,
                    desc: 8'(controller.g_tx[lane].slots.issue_cell.desc),
                    address: 10'(controller.g_tx[lane].slots.issue_cell.address),
                    position: 5'(controller.g_tx[lane].slots.issue_cell.position),
                    data: '0
                },
                write_data: controller.g_tx[lane].slots.capture_data
            };
        end
    end
    if (N_TX < MAX_PORTS) assign bus.physical_slots[MAX_PORTS-1:N_TX] = '0;

    assign bus.ram_write = '{ram_write.enable, 10'(ram_write.address), ram_write.data};
    assign bus.physical_memory = '{1'b1, ram_read.enable, 10'(ram_read.address),
        link_append.enable, 10'(link_append.predecessor), 10'(link_append.successor)};

    always_comb begin
        bus.caller = '0;
        bus.memory = '0;
        bus.stream = '0;
        bus.caller.reset_n = bus.reset_n;
        bus.caller.running = bus.running;
        bus.caller.initialized = bus.initialized;
        bus.caller.finish = bus.finish;
        bus.caller.ready = bus.ready;
        bus.memory.raw_read_data = bus.ram_read_data;
        bus.memory.cursor_before = 2'(controller.arbiter.cursor);
        // The edge monitor obtains the settled value from the same signal.
        bus.memory.cursor_after = bus.memory.cursor_before;
        bus.memory.issue_count = 2'($countones(controller.grant));
        bus.memory.capture_count = 2'(capture.enable);
        if (issue.enable) begin
            bus.memory.issue = '{issue.enable, 2'(issue.egress), issue.slot,
                8'(issue.cell_ref.desc), 10'(issue.cell_ref.address), 5'(issue.cell_ref.position),
                tx_lookup.enable, 10'(tx_next)};
        end
        if (capture.enable)
            bus.memory.capture = '{capture.enable, 2'(capture.egress), capture.slot, capture.data};
        if (abort_lookup.enable)
            bus.memory.abort_lookup = '{abort_lookup.enable, 10'(abort_lookup.address), 10'(cleanup_next)};
        if (bus.reset_n && bus.initialized && bus.running) begin
            bus.memory.write_cell = bus.write_cell;
            bus.memory.cleanup = bus.cleanup;
            bus.stream.returns[N_TX] = bus.cleanup;
            bus.stream.return_count[N_TX] = 2'(bus.cleanup.cell_return || bus.cleanup.desc_return);
        end

        for (int lane = 0; lane < N_TX; lane++) begin
            bus.caller.binding[lane] = observed_binding(binding[lane]);
            bus.caller.active_owner[lane] = observed_binding(active_owner[lane]);
            bus.caller.next_owner[lane] = observed_binding(next_owner[lane]);
            bus.caller.remaining[lane] = 8'(remaining[lane]);
            bus.stream.offer[lane] = observed_offer(egress[lane]);
            bus.stream.accept[lane] = '{accept[lane].beat, accept[lane].frame_final};
            if (tx_present[lane] || tx_final[lane])
                bus.stream.returns[lane] = '{tx_present[lane], tx_final[lane], 10'(tx_cell[lane]),
                    8'(tx_desc[lane]), 4'(tx_qid[lane])};
            bus.stream.return_count[lane] = 2'(tx_present[lane] || tx_final[lane]);
            bus.stream.active_after[lane] = bus.caller.active_owner[lane];
            bus.stream.next_after[lane] = bus.caller.next_owner[lane];
            bus.stream.remaining_after[lane] = bus.caller.remaining[lane];
        end
    end
endmodule

module memory_tx_serializer_dut #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_scheduler_types.svh"
    ,
`define TM_MULTI_ANSI_TYPES
`include "tm_payload_types.svh"
`undef TM_MULTI_ANSI_TYPES
)(
    input logic clk, rst_n, visible, ready,
    input cell_payload_t data,
    input memory_tx_model_pkg::metadata_t metadata,
    input logic [7:0] remaining,
    output memory_tx_model_pkg::offer_t observed,
    output memory_tx_model_pkg::accept_t accepted,
    output logic retired
);
    queue_metadata_t input_metadata;
    egress_t output_record;
    tm_scheduler_pkg::tx_accept_t feedback;

    assign input_metadata = '{rx_id_t'(metadata.ingress_id), metadata.tag_value,
        '0, cell_count_t'(2), metadata.length, metadata.original_ecn, metadata.mark_request};
    assign observed = output_record.valid ?
        '{output_record.valid, output_record.beat.data, output_record.beat.keep, output_record.beat.last,
          '{2'(output_record.source), 2'(output_record.destination), output_record.traffic_class,
            output_record.length, output_record.tag_value, output_record.original_ecn,
            output_record.mark_request}} : '0;
    assign accepted = '{feedback.beat, feedback.frame_final};

    tm_tx_serializer #(.DATA_W(DATA_W), .CELL_W(CELL_W), .offer_t(egress_t),
        .metadata_t(queue_metadata_t), .class_id_t(class_id_t), .tx_id_t(tx_id_t),
        .beat_count_t(beat_count_t)) serializer (
        .clk, .rst_n, .eligible(visible), .ready, .payload(data), .metadata(input_metadata),
        .traffic_class(metadata.traffic_class), .destination(tx_id_t'(metadata.egress_id)),
        .remaining(beat_count_t'(remaining)), .offer(output_record), .accept(feedback), .cell_final(retired)
    );
endmodule
