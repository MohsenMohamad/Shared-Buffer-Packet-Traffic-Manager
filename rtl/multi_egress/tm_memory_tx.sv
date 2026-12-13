// The scheduler, link store and payload RAM are independently substitutable.
module tm_memory_tx #(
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
) (
    input logic clk, rst_n, initialized, running,
    input queue_binding_t [N_TX-1:0] binding, active_owner, next_owner,
    input tm_scheduler_pkg::slot_index_t [N_TX-1:0] active_index,
    input logic [N_TX-1:0][tm_scheduler_pkg::FRAME_SLOTS-1:0] binding_write,
    input beat_count_t [N_TX-1:0] remaining,
    input logic [N_TX-1:0] egress_ready,
    output egress_t [N_TX-1:0] egress,
    output tm_scheduler_pkg::tx_accept_t [N_TX-1:0] accept,

    input payload_write_t committed_write,
    input cell_append_t committed_append,
    input cell_lookup_t cleanup_lookup,
    output payload_read_t ram_read,
    output payload_write_t ram_write,
    input cell_payload_t ram_data,
    output cell_append_t link_append,
    output cell_lookup_t tx_lookup, abort_lookup,
    input cell_id_t tx_next,

    output tx_issue_t issue,
    output tx_capture_t capture,
    output logic [N_TX-1:0] tx_present, tx_final,
    output cell_id_t [N_TX-1:0] tx_cell,
    output qid_t [N_TX-1:0] tx_qid,
    output desc_id_t [N_TX-1:0] tx_desc
);
`include "tm_multi_validate.svh"

    import tm_memory_tx_pkg::*;

    logic enabled;
    logic [N_TX-1:0] eligible, grant, lookup, cell_final, head_buffered;
    data_slot_t [N_TX-1:0] issue_slot;
    tx_cell_t [N_TX-1:0] selected_cell;
    cell_id_t [N_TX-1:0] retiring_address;
    qid_t [N_TX-1:0] retiring_qid;
    desc_id_t [N_TX-1:0] retiring_desc;

    assign enabled = rst_n && initialized && running;

    always_comb begin
        ram_write = committed_write;
        ram_write.enable = committed_write.enable && enabled;
        link_append = committed_append;
        link_append.enable = committed_append.enable && enabled;
        abort_lookup = cleanup_lookup;
        abort_lookup.enable = cleanup_lookup.enable && enabled;
    end

    tm_read_arbiter #(.N_TX(N_TX), .tx_id_t(tx_id_t)) arbiter (
        .clk, .rst_n, .eligible, .grant
    );

    always_comb begin
        issue = '0;
        for (int lane = 0; lane < N_TX; lane++) begin
            if (grant[lane]) begin
                issue.enable = 1'b1;
                issue.egress |= tx_id_t'(lane);
                issue.slot |= issue_slot[lane];
                issue.cell_ref |= selected_cell[lane];
            end
        end
    end
    assign ram_read = '{enable: issue.enable, address: issue.cell_ref.address};
    assign tx_lookup = '{enable: |lookup, address: issue.cell_ref.address};

    tm_tx_routes #(.LATENCY(MEM_RD_LATENCY), .tx_id_t(tx_id_t)) routes (
        .clk, .rst_n, .issue_enable(issue.enable), .issue_egress(issue.egress),
        .issue_slot(issue.slot), .due_enable(capture.enable),
        .due_egress(capture.egress), .due_slot(capture.slot)
    );
    assign capture.data = ram_data;

    for (genvar lane = 0; lane < N_TX; lane++) begin : g_tx
        logic has_credit, beat_eligible;
        // The bind checks the position. The return lane uses address and descriptor.
        /* verilator lint_off UNUSEDSIGNAL */
        tx_cell_t head_cell;
        /* verilator lint_on UNUSEDSIGNAL */
        cell_payload_t head_data;

        tm_tx_reader #(
            .binding_t(queue_binding_t), .cell_id_t(cell_id_t),
            .cell_count_t(cell_count_t), .tx_cell_t(tx_cell_t)
        ) reader (
            .clk, .rst_n, .enabled, .has_credit, .issue(grant[lane]),
            .active_index(active_index[lane]), .binding_write(binding_write[lane]),
            .binding(binding[lane]), .active_owner(active_owner[lane]), .next_owner(next_owner[lane]),
            .next_link(tx_next), .eligible(eligible[lane]), .lookup(lookup[lane]),
            .selected_cell(selected_cell[lane])
        );

        tm_tx_slots #(.payload_t(cell_payload_t), .tx_cell_t(tx_cell_t)) slots (
            .clk, .rst_n, .issue(grant[lane]),
            .capture(capture.enable && capture.egress == tx_id_t'(lane)),
            .retire(cell_final[lane]), .capture_slot(capture.slot),
            .issue_cell(selected_cell[lane]), .capture_data(capture.data),
            .has_credit, .head_buffered(head_buffered[lane]), .issue_slot(issue_slot[lane]), .head_cell, .head_data
        );

        // Ring order follows the issued cell order. The scheduler supplies
        // the pre-edge active metadata and frame-final boundary.
        assign beat_eligible = enabled && active_owner[lane].present && head_buffered[lane];

        tm_tx_serializer #(
            .DATA_W(DATA_W), .CELL_W(CELL_W), .offer_t(egress_t),
            .metadata_t(queue_metadata_t), .class_id_t(class_id_t), .tx_id_t(tx_id_t),
            .beat_count_t(beat_count_t)
        ) serializer (
            .clk, .rst_n, .eligible(beat_eligible), .ready(egress_ready[lane]),
            .payload(head_data), .metadata(active_owner[lane].metadata),
            .traffic_class(class_id_t'(active_owner[lane].qid)), .destination(tx_id_t'(lane)),
            .remaining(remaining[lane]), .offer(egress[lane]), .accept(accept[lane]),
            .cell_final(cell_final[lane])
        );

        assign retiring_address[lane] = head_cell.address;
        assign retiring_qid[lane] = active_owner[lane].qid;
        assign retiring_desc[lane] = head_cell.desc;
    end

    tm_tx_returns #(.N_TX(N_TX), .cell_id_t(cell_id_t), .qid_t(qid_t), .desc_id_t(desc_id_t)) returns (
        .accepted_cell_final(cell_final), .accept, .cell_address(retiring_address),
        .qid(retiring_qid), .desc(retiring_desc), .tx_present, .tx_final, .tx_cell, .tx_qid, .tx_desc
    );
endmodule
