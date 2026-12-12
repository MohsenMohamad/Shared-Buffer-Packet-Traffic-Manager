module tm_tx_reader #(
    parameter type binding_t = logic,
    parameter type cell_id_t = logic,
    parameter type cell_count_t = logic,
    parameter type tx_cell_t = logic
) (
    input logic clk, rst_n, enabled, has_credit, issue,
    input tm_scheduler_pkg::slot_index_t active_index,
    input logic [tm_scheduler_pkg::FRAME_SLOTS-1:0] binding_write,
    // Traverse committed addresses using the scheduler-owned records.
    /* verilator lint_off UNUSEDSIGNAL */
    input binding_t binding, active_owner, next_owner,
    /* verilator lint_on UNUSEDSIGNAL */
    input cell_id_t next_link,
    output logic eligible, lookup,
    output tx_cell_t selected_cell
);
    import tm_scheduler_pkg::*;

    typedef struct packed {
        cell_count_t position;
        cell_id_t address;
    } traversal_t;

    traversal_t [FRAME_SLOTS-1:0] traversal;
    traversal_t selected;
    slot_index_t read_index;
    logic active_unread;
    cell_count_t selected_count;

    // The scheduler owns the physical frame slots. Only the progress of
    // the read walk is stored here. Promotion changes the role of a walk.
    assign active_unread = active_owner.present &&
        traversal[active_index].position < active_owner.metadata.cells;
    assign read_index = active_unread ? active_index : ~active_index;
    assign selected = traversal[read_index];
    assign selected_count = active_unread ? active_owner.metadata.cells : next_owner.metadata.cells;
    assign eligible = enabled && has_credit && (active_unread ||
        (next_owner.present && selected.position < selected_count));
    assign selected_cell = '{
        address: selected.address,
        desc: active_unread ? active_owner.desc : next_owner.desc,
        position: selected.position
    };
    assign lookup = issue && selected.position + cell_count_t'(1) < selected_count;

    for (genvar slot = 0; slot < FRAME_SLOTS; slot++) begin : g_walk
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n)
                traversal[slot] <= '0;
            else if (enabled && binding_write[slot])
                traversal[slot] <= '{position: '0, address: binding.metadata.first_cell};
            else if (issue && read_index == slot_index_t'(slot)) begin
                traversal[slot].position <= selected.position + cell_count_t'(1);
                if (lookup)
                    traversal[slot].address <= next_link;
            end
        end
    end
endmodule
