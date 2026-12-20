// One ingress owns capture order, assembly, its staged FIFO and status ring.
module tm_ingress_lane #(
`include "tm_multi_parameters.svh"
`define TM_MULTI_ANSI_TYPES
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`undef TM_MULTI_ANSI_TYPES
    ,
`include "tm_ingress_types.svh"
) (
    input logic clk, rst_n, active,
    input tm_multi_fixed::ingress_t ingress,
    output logic ingress_ready,
    output tm_multi_fixed::disposition_t disposition,
    output header_candidate_t candidate,
    // The lane uses only the service and reservation fields of the batch record.
    /* verilator lint_off UNUSEDSIGNAL */
    input admission_decision_t decision,
    /* verilator lint_on UNUSEDSIGNAL */
    input desc_id_t grant_desc,
    output logic staged_ready,
    output cell_payload_t staged_payload,
    input logic write_take,
    input cell_id_t write_id,
    output logic link_needed,
    output cell_id_t link_predecessor,
    output queue_publication_t final_write,
    output status_slot_t final_slot,
    input logic publish_done,
    input status_slot_t publish_slot,
    output abort_context_t cleanup_q,
    input logic cleanup_take, cleanup_done,
    input cell_id_t cleanup_next,
    output logic idle,
    output logic capture_push,
    output logic [7:0] capture_class
);
`include "tm_multi_validate.svh"
    import tm_multi_fixed::*;

    localparam int CAPTURE_DEPTH = RX_CAPTURE_DEPTH;
    localparam int STAGE_DEPTH = RX_STAGING_CELLS;
    localparam int BEATS_PER_CELL = CELL_W / DATA_W;

    localparam type capture_slot_t = logic [$clog2(CAPTURE_DEPTH)-1:0];
    localparam type capture_count_t = logic [$clog2(CAPTURE_DEPTH+1)-1:0];
    localparam type stage_slot_t = logic [$clog2(STAGE_DEPTH)-1:0];
    localparam type stage_count_t = logic [$clog2(STAGE_DEPTH+1)-1:0];
    localparam type status_count_t = logic [$clog2(STATUS_DEPTH+1)-1:0];
    localparam type word_index_t = logic [$clog2(BEATS_PER_CELL)-1:0];
    localparam type byte_count_t = logic [$clog2(MAX_FRAME_BYTES+1)-1:0];

    typedef struct packed {
        logic present;
        status_slot_t slot;
        cell_id_t head;
        cell_id_t tail;
        cell_count_t assigned;
    } chain_t;

    capture_entry_t capture_mem [CAPTURE_DEPTH];
    capture_slot_t capture_head_q, capture_tail_q;
    capture_count_t capture_count_q;
    logic capture_first_q, service_first_q, drain_q;
    logic [7:0] capture_class_q;
    capture_entry_t head;

    // The tail follows the completed ring modulo STAGE_DEPTH. The count
    // distinguishes full from empty when head and tail coincide. A partial
    // cell occupies the tail without advancing it.
    staged_cell_t stage_metadata [STAGE_DEPTH];
    cell_payload_t stage_data [STAGE_DEPTH];
    stage_slot_t stage_head_q, stage_tail_q;
    stage_count_t closed_q, stage_used;
    word_index_t word_q;
    cell_count_t position_q;
    byte_count_t bytes_left_q;
    status_slot_t receiving_slot_q;
    stage_count_t receiving_closed_q;
    staged_cell_t staged_head;
    chain_t chain_q, chain_after_write;

    // A status slot is also a stable RX context index. Its generation cannot
    // pop before publication or cleanup, even after a descriptor is reused.
    ingress_metadata_t status_metadata [STATUS_DEPTH];
    receive_owner_t owner [STATUS_DEPTH];
    disposition_code_t status_code [STATUS_DEPTH];
    logic [STATUS_DEPTH-1:0] status_ready_q;
    status_slot_t status_head_q, status_tail_q;
    status_count_t status_count_q;

    logic status_pop, status_insert, owner_insert;
    logic service_pop, service_discard, bad_format, expected_last;
    logic assembly_write, assembly_close, abort_mark;
    logic receiving_live, same_receive_write;
    status_slot_t serviced_slot;
    byte_count_t bytes_left;
    word_index_t assembly_word;
    cell_count_t assembly_position;
    stage_count_t closed_after_write, receiving_after_write;
    stage_count_t invalidated_closed, aborted_unwritten;
    receive_owner_t granted_owner, abort_owner;
    status_slot_t abort_slot;
    logic [2:0] final_last_lane;
    logic [7:0] expected_keep;

    assign head = capture_mem[capture_head_q];
    // Decline full capture exchange. The stream-ready path is occupancy only.
    assign ingress_ready = active && capture_count_q < capture_count_t'(CAPTURE_DEPTH);
    assign capture_push = ingress_ready && ingress.valid;
    assign capture_class = capture_first_q ? ingress.metadata.traffic_class : capture_class_q;
    assign stage_used = closed_q + stage_count_t'(word_q != '0);

    assign status_pop = active && status_count_q != '0 && status_ready_q[status_head_q];
    always_comb begin
        disposition = '0;
        if (status_pop) begin
            disposition = '{
                valid: 1'b1, code: status_code[status_head_q],
                length: status_metadata[status_head_q].length,
                destination: status_metadata[status_head_q].destination,
                traffic_class: status_metadata[status_head_q].traffic_class,
                tag_value: status_metadata[status_head_q].tag_value
            };
        end
    end

    assign bytes_left = service_first_q ? byte_count_t'(head.metadata.length) : bytes_left_q;
    assign expected_last = bytes_left <= byte_count_t'(8);
    assign final_last_lane = 3'(bytes_left) - 3'd1;
    assign expected_keep = expected_last ? (8'hff >> (3'd7 - final_last_lane)) : 8'hff;
    assign bad_format = head.beat.last != expected_last || head.beat.keep != expected_keep;
    assign candidate = '{
        eligible: active && capture_count_q != '0 && head.first && service_first_q && !drain_q &&
            !cleanup_q.pending && (status_count_q < status_count_t'(STATUS_DEPTH) || status_pop),
        malformed: bad_format,
        stage_room: stage_used < stage_count_t'(STAGE_DEPTH) || write_take,
        metadata: head.metadata
    };

    always_comb begin : service
        service_pop = 1'b0;
        service_discard = 1'b0;
        abort_mark = 1'b0;
        if (active && capture_count_q != '0) begin
            if (drain_q) begin
                service_pop = 1'b1;
                service_discard = 1'b1;
            end else if (service_first_q) begin
                service_pop = decision.present;
                service_discard = decision.present && (decision.result == RX_REJECT || bad_format);
                abort_mark = decision.present && decision.result == RX_GRANT && bad_format;
            end else begin
                service_pop = bad_format || word_q != '0 || candidate.stage_room;
                service_discard = bad_format;
                abort_mark = bad_format;
            end
        end
    end
    assign status_insert = decision.present;
    assign owner_insert = status_insert && decision.result == RX_GRANT;
    assign granted_owner = '{desc: grant_desc, qid: decision.qid, cells: decision.requested};
    assign serviced_slot = service_first_q ? status_tail_q : receiving_slot_q;
    assign assembly_word = service_first_q ? '0 : word_q;
    assign assembly_position = service_first_q ? '0 : position_q;
    assign assembly_write = service_pop && !service_discard;
    assign assembly_close = assembly_write &&
        (head.beat.last || assembly_word == word_index_t'(BEATS_PER_CELL-1));

    assign staged_ready = closed_q != '0;
    assign staged_head = stage_metadata[stage_head_q];
    assign staged_payload = stage_data[stage_head_q];
    assign link_needed = staged_head.position != '0;
    assign link_predecessor = chain_q.tail;
    assign final_slot = staged_head.slot;
    // Mid-frame service can mean either assembly or discard. Only assembly
    // owns a receive slot and its contiguous suffix of completed entries.
    assign receiving_live = !service_first_q && !drain_q;
    assign same_receive_write = write_take && receiving_live &&
        staged_head.slot == receiving_slot_q;
    assign closed_after_write = closed_q - stage_count_t'(write_take);
    assign receiving_after_write = receiving_closed_q - stage_count_t'(same_receive_write);
    assign invalidated_closed = abort_mark && receiving_live ? receiving_closed_q : '0;
    assign aborted_unwritten = invalidated_closed -
        stage_count_t'(abort_mark && same_receive_write);

    always_comb begin : materialize
        chain_after_write = chain_q;
        final_write = '0;
        if (write_take) begin
            chain_after_write = '{
                present: !staged_head.final_cell,
                slot: staged_head.slot,
                head: link_needed ? chain_q.head : write_id,
                tail: write_id,
                assigned: staged_head.position + cell_count_t'(1)
            };
            if (staged_head.final_cell) begin
                final_write.present = 1'b1;
                final_write.qid = owner[staged_head.slot].qid;
                final_write.desc = owner[staged_head.slot].desc;
                final_write.metadata.tag_value = status_metadata[staged_head.slot].tag_value;
                final_write.metadata.length = status_metadata[staged_head.slot].length;
                final_write.metadata.original_ecn = status_metadata[staged_head.slot].original_ecn;
                final_write.metadata.first_cell = chain_after_write.head;
                final_write.metadata.cells = owner[staged_head.slot].cells;
            end
        end
    end

    assign abort_slot = serviced_slot;
    assign abort_owner = service_first_q ? granted_owner : owner[receiving_slot_q];
    assign idle = capture_count_q == '0 && stage_used == '0 && status_count_q == '0 &&
        !cleanup_q.pending && !chain_q.present && service_first_q && capture_first_q && !drain_q;

    always_ff @(posedge clk) begin
        if (capture_push) begin
            capture_mem[capture_tail_q] <= '{
                first: capture_first_q, beat: ingress.beat, metadata: ingress.metadata
            };
        end
        if (assembly_close) begin
            stage_metadata[stage_tail_q] <= '{
                slot: serviced_slot, position: assembly_position, final_cell: head.beat.last
            };
        end
        if (status_insert) status_metadata[status_tail_q] <= head.metadata;
        if (owner_insert) owner[status_tail_q] <= granted_owner;
    end

    // One write enable per physical word, with no reset on the data array.
    for (genvar slot = 0; slot < STAGE_DEPTH; slot++) begin : g_stage_slot
        for (genvar word = 0; word < BEATS_PER_CELL; word++) begin : g_word
            always_ff @(posedge clk) begin
                if (assembly_write && stage_tail_q == stage_slot_t'(slot) &&
                    assembly_word == word_index_t'(word))
                    stage_data[slot][word*DATA_W +: DATA_W] <= head.beat.data;
            end
        end
    end

    for (genvar slot = 0; slot < STATUS_DEPTH; slot++) begin : g_status_slot
        wire insert = status_insert && status_tail_q == status_slot_t'(slot);
        wire publish = publish_done && publish_slot == status_slot_t'(slot);
        wire abort_done = cleanup_done && cleanup_q.slot == status_slot_t'(slot);
        always_ff @(posedge clk) begin
            if (insert) status_code[slot] <= decision.reason;
            else if (publish) status_code[slot] <= COMMITTED;
            else if (abort_done) status_code[slot] <= FRAME_ERROR;
        end
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) status_ready_q[slot] <= 1'b0;
            else if (insert) status_ready_q[slot] <= decision.result == RX_REJECT;
            else if (publish || abort_done) status_ready_q[slot] <= 1'b1;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin : capture_and_status
        if (!rst_n) begin
            capture_head_q <= '0;
            capture_tail_q <= '0;
            capture_count_q <= '0;
            capture_first_q <= 1'b1;
            capture_class_q <= '0;
            service_first_q <= 1'b1;
            drain_q <= 1'b0;
            status_head_q <= '0;
            status_tail_q <= '0;
            status_count_q <= '0;
        end else begin
            capture_count_q <= capture_count_q + capture_count_t'(capture_push) -
                capture_count_t'(service_pop);
            if (capture_push) begin
                if (capture_first_q) capture_class_q <= ingress.metadata.traffic_class;
                capture_first_q <= ingress.beat.last;
                capture_tail_q <= capture_tail_q + capture_slot_t'(1);
            end
            if (service_pop) begin
                service_first_q <= head.beat.last;
                drain_q <= service_discard && !head.beat.last;
                capture_head_q <= capture_head_q + capture_slot_t'(1);
            end
            status_count_q <= status_count_q + status_count_t'(status_insert) -
                status_count_t'(status_pop);
            if (status_insert) status_tail_q <= status_tail_q + status_slot_t'(1);
            if (status_pop) status_head_q <= status_head_q + status_slot_t'(1);
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin : receive_and_cleanup
        if (!rst_n) begin
            stage_head_q <= '0;
            stage_tail_q <= '0;
            closed_q <= '0;
            word_q <= '0;
            position_q <= '0;
            bytes_left_q <= '0;
            receiving_slot_q <= '0;
            receiving_closed_q <= '0;
            chain_q <= '0;
            cleanup_q <= '0;
        end else begin
            // Pop the accepted old head, discard the remaining aborted suffix,
            // then account for a closure. Occupancies use the full count width;
            // only the tail movement wraps modulo STAGE_DEPTH.
            closed_q <= closed_after_write - aborted_unwritten + stage_count_t'(assembly_close);
            stage_tail_q <= stage_tail_q - stage_slot_t'(aborted_unwritten) +
                stage_slot_t'(assembly_close);
            if (write_take) stage_head_q <= stage_head_q + stage_slot_t'(1);

            if (assembly_write) begin
                word_q <= assembly_close ? '0 : assembly_word + word_index_t'(1);
                position_q <= head.beat.last ? '0 :
                    assembly_position + cell_count_t'(assembly_close);
                bytes_left_q <= head.beat.last ? '0 : bytes_left - byte_count_t'(8);
                receiving_slot_q <= serviced_slot;
            end else if (abort_mark) begin
                word_q <= '0;
                position_q <= '0;
                bytes_left_q <= '0;
            end
            if (abort_mark || (assembly_write && head.beat.last)) receiving_closed_q <= '0;
            else receiving_closed_q <= receiving_after_write + stage_count_t'(assembly_close);

            chain_q <= chain_after_write;
            if (cleanup_take) begin
                if (cleanup_done) cleanup_q.pending <= 1'b0;
                else begin
                    cleanup_q.head <= cleanup_next;
                    cleanup_q.remaining <= cleanup_q.remaining - cell_count_t'(1);
                end
            end
            if (abort_mark) begin
                cleanup_q <= '{
                    pending: 1'b1, slot: abort_slot, owner: abort_owner, head: '0, remaining: '0
                };
                if (chain_after_write.present && chain_after_write.slot == abort_slot) begin
                    cleanup_q.head <= chain_after_write.head;
                    cleanup_q.remaining <= chain_after_write.assigned;
                    chain_q.present <= 1'b0;
                end
            end
        end
    end

`ifdef TM_INGRESS_ASSERTIONS
    assert_mark_queues_cleanup: assert property (@(posedge clk) disable iff (!rst_n)
        abort_mark |=> cleanup_q.pending);
    assert_cleanup_clears: assert property (@(posedge clk) disable iff (!rst_n)
        cleanup_done |=> !cleanup_q.pending);
    assert_held_capture: assert property (@(posedge clk) disable iff (!rst_n)
        capture_count_q != '0 && !service_pop |=> $stable(capture_head_q));

    always @(posedge clk) begin
        if (rst_n) begin
            assert_capture_bound: assert (capture_count_q <= capture_count_t'(CAPTURE_DEPTH));
            assert_stage_bound: assert (stage_used <= stage_count_t'(STAGE_DEPTH));
            assert_stage_ring: assert (stage_tail_q == stage_head_q + stage_slot_t'(closed_q));
            assert_write_owns_head: assert (!write_take || closed_q != '0);
            assert_write_owns_suffix: assert (!same_receive_write || receiving_closed_q != '0);
            assert_abort_owns_suffix: assert (!abort_mark || aborted_unwritten <= closed_after_write);
            assert_receive_context: assert (!active || (receiving_live ?
                (status_count_t'(status_slot_t'(receiving_slot_q - status_head_q)) < status_count_q &&
                 !status_ready_q[receiving_slot_q]) : (receiving_closed_q == '0 && word_q == '0)));
            assert_status_bound: assert (status_count_q <= status_count_t'(STATUS_DEPTH));
            assert_capture_order: assert (!service_pop || head.first == service_first_q);
            assert_no_fault_bytes: assert (!abort_mark || !assembly_write);
            assert_cleanup_exclusive: assert (!(abort_mark && cleanup_q.pending));
            assert_cleanup_completion: assert (!cleanup_done ||
                (cleanup_take && cleanup_q.pending && cleanup_q.remaining <= cell_count_t'(1)));
            assert_chain_tail: assert (!write_take || !link_needed ||
                (chain_q.present && chain_q.slot == staged_head.slot &&
                 chain_q.assigned == staged_head.position));
            assert_status_exchange: assert (!status_insert || status_count_q < status_count_t'(STATUS_DEPTH) ||
                status_pop);
            assert_distinct_completions: assert (!(publish_done && cleanup_done &&
                publish_slot == cleanup_q.slot));
            assert_stage_suffix: assert (receiving_closed_q <= closed_q);
        end
    end

    for (genvar slot = 0; slot < STAGE_DEPTH; slot++) begin : g_stage_ownership
        wire stage_slot_t offset = stage_slot_t'(slot) - stage_head_q;
        always @(posedge clk) begin
            if (rst_n && stage_count_t'(offset) < closed_q) begin
                assert_suffix_partition: assert (
                    (receiving_live && stage_metadata[slot].slot == receiving_slot_q) ==
                    (stage_count_t'(offset) >= closed_q - receiving_closed_q));
            end
        end
    end
`endif
endmodule
