logic [N_RX-1:0] reserve_commit, rank_valid;
cell_count_t [N_RX-1:0] reserve_cells;
qid_t [N_RX-1:0] reserve_qid;
desc_id_t [N_RX-1:0] rank_id, grant_desc;
logic write_offer, write_accept;
cell_id_t write_id;
cell_count_t free_cells, unreserved, reserved_free;
desc_count_t free_desc;
cell_count_t [N_Q-1:0] held;
memory_tx_model_pkg::return_t cleanup_at_pool;

assign publication = queue_record(bus.publication);
for (genvar qid = 0; qid < N_Q; qid++) begin : g_queue_policy
    assign queue_config[qid] = '{tm_scheduler_pkg::quantum_t'(MAX_FRAME_BYTES), '0};
end
for (genvar lane = 0; lane < N_TX; lane++) begin : g_schedule
    assign port_config[lane] = '{mode: tm_multi_fixed::PACKET_RR, strict_class: '0, bucket: '0};
end
for (genvar lane = 0; lane < N_RX; lane++) begin : g_reservation
    assign reserve_commit[lane] = bus.pool_requests.reserve[lane];
    assign reserve_cells[lane] = cell_count_t'(bus.pool_requests.cells[lane]);
    assign reserve_qid[lane] = qid_t'(bus.pool_requests.qid[lane]);
end
assign write_offer = bus.write_cell.present;
always_comb begin
    bus.allocated_cell = bus.write_cell;
    bus.allocated_cell.present = write_accept;
    bus.allocated_cell.address = 10'(write_id);
end

tm_memory_tx_pooled #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) pooled (
    .clk(bus.clk), .rst_n(bus.reset_n), .run_enable(bus.running),
    .queue_config, .port_config, .publication, .egress_ready(bus.ready[N_TX-1:0]), .egress,
    .reserve_commit, .reserve_cells, .reserve_qid, .rank_valid, .rank_id, .grant_desc,
    .write_offer, .write_accept, .write_id, .committed_write, .committed_append,
    .cleanup_lookup, .cleanup_next, .cleanup_present(bus.cleanup.cell_return || bus.cleanup.desc_return),
    .cleanup_has_cell(bus.cleanup.cell_return), .cleanup_done(bus.cleanup.desc_return),
    .cleanup_cell(cell_id_t'(bus.cleanup.address)), .cleanup_qid(qid_t'(bus.cleanup.qid)),
    .cleanup_desc(desc_id_t'(bus.cleanup.desc)),
    .cleanup_released(cell_count_t'(bus.pool_requests.cleanup_release)),
    .initialized, .running, .free_cells, .unreserved, .reserved_free, .free_desc, .held,
    .ram_read, .ram_write, .ram_data(bus.ram_read_data)
);
tm_payload_store #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) store (
    .clk(bus.clk), .read_command(ram_read), .write_command(ram_write), .read_data(bus.ram_read_data)
);
assign store_read = store.read_command;
assign store_write = store.write_command;
assign bus.settled_link = 10'(pooled.system.links.successors[appended_at]);
assign actual_tx_lookup = pooled.system.links.tx_lookup;

`define TX_SYSTEM pooled.system
assign binding = `TX_SYSTEM.binding;
assign active_owner = `TX_SYSTEM.active_owner;
assign next_owner = `TX_SYSTEM.next_owner;
assign remaining = `TX_SYSTEM.remaining;
assign accept = `TX_SYSTEM.accept;
assign issue = `TX_SYSTEM.issue;
assign capture = `TX_SYSTEM.capture;
assign link_append = `TX_SYSTEM.link_append;
assign tx_lookup = `TX_SYSTEM.tx_lookup;
assign tx_next = `TX_SYSTEM.tx_next;
assign abort_lookup = `TX_SYSTEM.abort_lookup;
`include "memory_tx_frame_probe.svh"
`define TX_CONTROLLER pooled.system.controller
`include "memory_tx_slot_probe.svh"
`undef TX_CONTROLLER
`undef TX_SYSTEM

assign tx_present = pooled.pools.tx_present;
assign tx_final = pooled.pools.tx_final;
assign tx_cell = pooled.pools.tx_cell;
assign tx_desc = pooled.pools.tx_desc;
assign tx_qid = pooled.pools.tx_qid;
assign cleanup_at_pool = '{pooled.pools.cell_present[N_TX], pooled.pools.desc_present[N_TX],
    10'(pooled.pools.return_cell[N_TX]), 8'(pooled.pools.return_desc[N_TX]),
    4'(pooled.pools.release_qid[N_TX])};

always_comb begin
    bus.pool_pins = '0;
    bus.pool_pins.connected = 1;
    bus.pool_pins.ready = pooled.pools.ready;
    bus.pool_pins.write_offer = pooled.pools.write_offer;
    bus.pool_pins.write_accept = pooled.pools.write_accept;
    bus.pool_pins.write_id = 10'(pooled.pools.write_id);
    bus.pool_pins.request.cleanup_release = 11'(pooled.pools.cleanup_released);
    for (int lane = 0; lane < N_RX; lane++) begin
        bus.pool_pins.request.reserve[lane] = pooled.pools.reserve_commit[lane];
        bus.pool_pins.request.cells[lane] = 11'(pooled.pools.reserve_cells[lane]);
        bus.pool_pins.request.qid[lane] = 4'(pooled.pools.reserve_qid[lane]);
        bus.pool_pins.grant_desc[lane] = 8'(pooled.grant_desc[lane]);
    end
    bus.pool_pins.before_edge.cells = 11'(free_cells);
    bus.pool_pins.before_edge.unreserved = 11'(unreserved);
    bus.pool_pins.before_edge.reserved = 11'(reserved_free);
    bus.pool_pins.before_edge.descriptors = 9'(free_desc);
    for (int qid = 0; qid < N_Q; qid++) bus.pool_pins.before_edge.held[qid] = 11'(held[qid]);
end
