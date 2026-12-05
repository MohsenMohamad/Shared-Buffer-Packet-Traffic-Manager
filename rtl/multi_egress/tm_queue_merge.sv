// Merge the append and committed pop against one old queue view.
module tm_queue_merge #(
    parameter type state_t = logic,
    parameter type desc_id_t = logic,
    parameter type desc_count_t = logic
) (
    input  state_t old_state,
    input  logic append, remove,
    input  desc_id_t publication_desc, successor,
    output state_t next_state,
    output logic take_publication, follow_successor, append_link
);
    logic last;

    assign last = old_state.depth == desc_count_t'(1);
    assign take_publication = append && (!old_state.active || (remove && last));
    assign follow_successor = remove && !last;
    assign append_link = append && old_state.active && !(remove && last);

    always_comb begin
        next_state = old_state;
        next_state.active = append || (old_state.active && !(remove && last));
        case ({append, remove})
            2'b10: next_state.depth = old_state.depth + desc_count_t'(1);
            2'b01: next_state.depth = old_state.depth - desc_count_t'(1);
            default: next_state.depth = old_state.depth;
        endcase
        if (append)
            next_state.tail = publication_desc;
        if (take_publication)
            next_state.head = publication_desc;
        else if (follow_successor)
            next_state.head = successor;
    end
endmodule
