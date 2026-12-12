// Check production port connections and route delay independently of scheduler and store policy.
module memory_tx_wiring_formal #(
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
    input logic clk, rst_n, initialized, running,
    input queue_binding_t [N_TX-1:0] binding, active_owner, next_owner,
    input tm_scheduler_pkg::slot_index_t [N_TX-1:0] active_index,
    input logic [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] binding_write,
    input beat_count_t [N_TX-1:0] remaining,
    input logic [N_TX-1:0] ready,
    input payload_write_t committed_write,
    input cell_append_t committed_append,
    input cell_lookup_t cleanup_lookup,
    input cell_payload_t ram_data,
    input cell_id_t tx_next
);
    import tm_memory_tx_pkg::*;
    logic sampled = 0;
    logic enabled;
    logic [N_TX-1:0] return_cell, return_desc;
    cell_id_t [N_TX-1:0] returned_address;
    desc_id_t [N_TX-1:0] returned_descriptor;
    qid_t [N_TX-1:0] returned_queue;
    egress_t [N_TX-1:0] offers;
    tm_scheduler_pkg::tx_accept_t [N_TX-1:0] accepts;
    tx_issue_t issue;
    tx_capture_t capture;
    payload_read_t ram_read;
    payload_write_t ram_write;
    cell_lookup_t tx_lookup, abort_lookup;
    cell_append_t link_append;

    typedef struct packed {
        logic present;
        tx_id_t lane;
        data_slot_t slot;
    } route_t;
    route_t [MEM_RD_LATENCY-1:0] received;
    route_t due;
    assign due = received[MEM_RD_LATENCY-1];
    assign enabled = rst_n && initialized && running;

    tm_memory_tx #(.PROFILE(PROFILE), .MEM_RD_LATENCY(MEM_RD_LATENCY)) dut (
        .clk, .rst_n, .initialized, .running, .binding, .active_owner, .next_owner, .active_index,
        .binding_write, .remaining, .egress_ready(ready), .egress(offers), .accept(accepts),
        .committed_write, .committed_append, .cleanup_lookup, .ram_read, .ram_write, .ram_data,
        .link_append, .tx_lookup, .abort_lookup, .tx_next, .issue, .capture,
        .tx_present(return_cell), .tx_final(return_desc), .tx_cell(returned_address),
        .tx_qid(returned_queue), .tx_desc(returned_descriptor)
    );

    always @(posedge clk) begin
        sampled <= 1;
        if (!sampled) assume (!rst_n);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) received <= '0;
        else begin
            received[0] <= '{issue.enable, issue.egress, issue.slot};
            for (int index = 1; index < MEM_RD_LATENCY; index++)
                received[index] <= received[index-1];
        end
    end

    always @(posedge clk) if (sampled) begin
        a_delay: assert (capture.enable == (rst_n && due.present) &&
                        (!capture.enable || {capture.egress, capture.slot} == {due.lane, due.slot}));
        a_capture_data: assert (capture.data == ram_data);
        a_memory_commands: assert (ram_read == {issue.enable, issue.cell_ref.address} &&
            ram_write == {enabled && committed_write.enable, committed_write.address, committed_write.data} &&
            link_append == {enabled && committed_append.enable, committed_append.predecessor,
                            committed_append.successor} &&
            abort_lookup == {enabled && cleanup_lookup.enable, cleanup_lookup.address});
    end

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_lane
        wire selected = issue.enable && issue.egress == tx_id_t'(lane);
        wire presented = enabled && active_owner[lane].present && dut.g_tx[lane].slots.head_buffered;
        wire accepted = presented && ready[lane];
        wire done = accepted && remaining[lane] == beat_count_t'(1);
        // head_buffered is the slot partition's interface predicate. The
        // slot proof supplies the ordered, populated head interpretation.
        always @(posedge clk) if (sampled) begin
            a_insert_token: assert ($onehot(dut.g_tx[lane].slots.insert));
            a_read_reservation: assert (dut.g_tx[lane].reader.issue == selected &&
                dut.g_tx[lane].reader.has_credit == dut.g_tx[lane].slots.has_credit &&
                (!selected || (dut.g_tx[lane].slots.issue_cell == issue.cell_ref &&
                               dut.g_tx[lane].slots.issue_slot == issue.slot)));
            a_serializer_inputs: assert (dut.g_tx[lane].serializer.eligible == presented &&
                dut.g_tx[lane].serializer.ready == ready[lane] &&
                dut.g_tx[lane].serializer.remaining == remaining[lane] &&
                dut.g_tx[lane].serializer.payload == dut.g_tx[lane].slots.head_data &&
                dut.g_tx[lane].serializer.metadata == active_owner[lane].metadata);
            a_scheduler_feedback: assert (accepts[lane] == {accepted, done});
            a_return_wires: assert (return_cell[lane] == dut.g_tx[lane].serializer.cell_final &&
                return_desc[lane] == done &&
                (!return_cell[lane] || (returned_address[lane] == dut.g_tx[lane].slots.head_cell.address &&
                    returned_descriptor[lane] == dut.g_tx[lane].slots.head_cell.desc &&
                    returned_queue[lane] == active_owner[lane].qid)));
        end
        for (genvar slot = 0; slot < DATA_SLOTS; slot++) begin : g_slot
            logic written, reserved;
            cell_payload_t written_data;
            tx_cell_t reserved_cell;
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    written <= 0;
                    reserved <= 0;
                end else begin
                    written <= due.present && due.lane == tx_id_t'(lane) && due.slot == data_slot_t'(slot);
                    reserved <= selected && issue.slot == data_slot_t'(slot);
                end
            end
            always @(posedge clk) begin
                written_data <= ram_data;
                reserved_cell <= issue.cell_ref;
            end
            always @(posedge clk) if (sampled) begin
                a_capture_destination: assert (dut.g_tx[lane].slots.g_slot[slot].capture_here ==
                    (rst_n && due.present && due.lane == tx_id_t'(lane) && due.slot == data_slot_t'(slot)));
                a_reservation_destination: assert (dut.g_tx[lane].slots.g_slot[slot].reserve_here ==
                    (selected && issue.slot == data_slot_t'(slot)));
                a_payload_commit: assert (!written || dut.g_tx[lane].slots.payload[slot] == written_data);
                a_reference_commit: assert (!reserved || dut.g_tx[lane].slots.cell_ref[slot] == reserved_cell);
            end
        end
    end
endmodule
