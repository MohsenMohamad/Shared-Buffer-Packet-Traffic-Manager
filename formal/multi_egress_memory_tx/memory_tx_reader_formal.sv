module memory_tx_reader_formal #(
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
    input logic clk, rst_n, want_bind, want_retire, arbiter_select, credit,
    input cell_id_t first_cell, next_link,
    input desc_id_t descriptor,
    input logic [15:0] length
);
    import tm_scheduler_pkg::*;
    logic sampled = 0;
    slot_index_t active_index, write_index, read_index;
    queue_binding_t [FRAME_SLOTS-1:0] owners;
    queue_binding_t binding;
    logic [FRAME_SLOTS-1:0] writes;
    cell_count_t [FRAME_SLOTS-1:0] cells_read;
    cell_id_t [FRAME_SLOTS-1:0] next_address;
    logic retire, bind_new, can_issue, has_active_work, has_next_work, issue;
    logic eligible, lookup;
    tx_cell_t selected;
    cell_count_t count;

    always @(posedge clk) begin
        sampled <= 1;
        if (!sampled) assume (!rst_n);
    end

    assign count = cell_count_t'((int'(length)+63)/64);
    assign retire = rst_n && want_retire && owners[active_index].present &&
        cells_read[active_index] == owners[active_index].metadata.cells;
    assign bind_new = rst_n && want_bind && !owners[~active_index].present &&
        length >= 60 && length <= 16'(MAX_FRAME_BYTES) &&
        (!owners[active_index].present || owners[active_index].desc != descriptor);
    assign write_index = (!owners[active_index].present || retire) ? active_index : ~active_index;
    assign binding = '{bind_new, '0, descriptor, '{'0, '0, first_cell, count, length, '0, 1'b0}};
    assign writes = bind_new ? (2'b01 << write_index) : '0;

    assign has_active_work = owners[active_index].present &&
        cells_read[active_index] < owners[active_index].metadata.cells;
    assign has_next_work = owners[~active_index].present &&
        cells_read[~active_index] < owners[~active_index].metadata.cells;
    assign read_index = has_active_work ? active_index : ~active_index;
    assign can_issue = rst_n && credit && (has_active_work || has_next_work);
    assign issue = can_issue && arbiter_select;

    tm_tx_reader #(.binding_t(queue_binding_t), .cell_id_t(cell_id_t),
        .cell_count_t(cell_count_t), .tx_cell_t(tx_cell_t)) dut (
        .clk, .rst_n, .enabled(rst_n), .has_credit(credit), .issue, .active_index,
        .binding_write(writes), .binding, .active_owner(owners[active_index]),
        .next_owner(owners[~active_index]), .next_link, .eligible, .lookup, .selected_cell(selected)
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) active_index <= 0;
        else if (retire && owners[~active_index].present) active_index <= ~active_index;
    end

    for (genvar slot = 0; slot < FRAME_SLOTS; slot++) begin : g_owner
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                owners[slot] <= '0;
                cells_read[slot] <= '0;
                next_address[slot] <= '0;
            end else if (writes[slot]) begin
                owners[slot] <= binding;
                cells_read[slot] <= '0;
                next_address[slot] <= first_cell;
            end else begin
                if (retire && active_index == slot_index_t'(slot)) owners[slot] <= '0;
                if (issue && read_index == slot_index_t'(slot)) begin
                    cells_read[slot] <= cells_read[slot] + 1'b1;
                    if (cells_read[slot] + 1'b1 < owners[slot].metadata.cells)
                        next_address[slot] <= next_link;
                end
            end
        end
        always @(posedge clk) if (sampled) begin
            a_walk_state: assert (dut.traversal[slot].position == cells_read[slot] &&
                                  dut.traversal[slot].address == next_address[slot]);
        end
    end

    always @(posedge clk) if (sampled) begin
        a_reader_eligible: assert (eligible == can_issue);
        a_reader_selection: assert (!issue ||
            selected == tx_cell_t'({next_address[read_index], owners[read_index].desc, cells_read[read_index]}));
        a_reader_lookup: assert (lookup == (issue &&
            cells_read[read_index] + 1'b1 < owners[read_index].metadata.cells));
        c_successor_prefetch: cover (issue && !has_active_work && has_next_work && !retire &&
                                    owners[active_index].present);
        c_promotion: cover (retire && owners[~active_index].present);
        c_same_edge_replace: cover (retire && bind_new);
        c_final_link_ignored: cover (issue && !lookup && next_link != selected.address);
    end
endmodule
