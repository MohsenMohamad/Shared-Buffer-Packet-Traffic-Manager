// One production lane. Independent logical owners and an age-ordered read
// ledger supply the contract side of the scheduler, reader and slot cuts.
module memory_tx_ownership_formal #(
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
    ,
    parameter int MUTATION_NEIGHBOR = 0
)(
    input logic clk, rst_n, ready, request_binding, grant_opportunity, data_token, select_lifetime,
    input logic [15:0] length,
    input desc_id_t descriptor,
    input cell_id_t first_address,
    input class_id_t traffic_class,
    input cell_id_t [(PROFILE == 1 ? (MAX_FRAME_BYTES+63)/64 : 1)-1:0] offered_addresses
);
    import tm_scheduler_pkg::*;
    import tm_memory_tx_pkg::*;
    localparam int AGE_W = $clog2(MEM_RD_LATENCY+1);
    localparam int FRAME_CELLS = (MAX_FRAME_BYTES+63)/64;
    localparam int EXPLICIT_CELLS = PROFILE == 1 ? FRAME_CELLS : 1;
    typedef cell_id_t [EXPLICIT_CELLS-1:0] chain_t;
    typedef struct packed {
        queue_binding_t record;
        beat_count_t beats;
        cell_count_t read_count, retired;
        logic watched, token;
        chain_t chain;
    } owner_t;
    typedef struct packed {
        tx_cell_t cell_ref;
        logic [AGE_W-1:0] wait_edges;
        logic watched, token;
    } entry_t;

    logic [1:0] reset_samples = 0;
    logic selected, retired_seen, previous_token, sampled_issue = 0;
    desc_id_t previous_desc;
    logic reset_reuse_pending = 0;
    logic [1:0] completed_lifetimes;
    desc_id_t sampled_descriptor;
    cell_id_t sampled_address;
    logic sampled_token;
    owner_t active, successor, active_after, successor_after, requested, read_owner;
    entry_t [DATA_SLOTS-1:0] ordered;
    logic [2:0] occupied;
    logic [DATA_SLOTS-1:0] physically_owned;
    logic model_issue, model_eligible, model_take, model_final, model_retire, model_bind;
    logic has_active_reads, has_successor_reads;
    logic credit, reader_eligible, lookup, head_buffered, head_token, cell_final;
    logic due, ram_token;
    logic [MEM_RD_LATENCY-1:0] token_pipe;
    queue_binding_t actual_active, actual_successor, binding;
    logic window;
    slot_control_t [FRAME_SLOTS-1:0] controls;
    logic [FRAME_SLOTS-1:0] writes;
    slot_index_t active_index;
    beat_count_t remaining;
    tx_cell_t read_ref, physical_head, expected_ref;
    data_slot_t selected_slot, due_slot, oldest_slot;
    tx_accept_t feedback;
    egress_t offer;
    logic cell_return, descriptor_return;
    cell_id_t returned_cell;
    qid_t returned_queue;
    desc_id_t returned_descriptor;
    cell_count_t input_cells;
    beat_count_t input_beats, beats_sent;
    typedef logic [$bits(cell_id_t):0] address_edge_t;
    address_edge_t new_end, active_begin, active_end;
    cell_id_t link_data;
    chain_t offered_chain;
    logic legal_chain;
    typedef logic [$bits(cell_count_t)+1:0] credit_count_t;
    credit_count_t active_pending;

    function automatic cell_id_t address_of(owner_t owner, cell_count_t position);
        if (PROFILE == 1) return owner.chain[position];
        return owner.record.metadata.first_cell + cell_id_t'(position);
    endfunction

    function automatic beat_count_t frame_beats(logic [15:0] bytes);
        return beat_count_t'((int'(bytes)+7)/8);
    endfunction

    function automatic cell_count_t frame_cells(logic [15:0] bytes);
        return cell_count_t'((int'(bytes)+63)/64);
    endfunction

    function automatic data_slot_t wrap_slot(logic [3:0] ordinal);
        return ordinal >= 4'(DATA_SLOTS) ? data_slot_t'(ordinal-4'(DATA_SLOTS)) : data_slot_t'(ordinal);
    endfunction

    always @(posedge clk) begin
        if (reset_samples < 2) begin
            assume (!rst_n);
            reset_samples <= reset_samples + 1'b1;
        end
        sampled_issue <= model_issue;
        if (model_issue) begin
            sampled_descriptor <= expected_ref.desc;
            sampled_address <= expected_ref.address;
            sampled_token <= read_owner.token;
        end
        if (!rst_n && sampled_issue) reset_reuse_pending <= 1;
    end

    assign input_cells = frame_cells(length);
    assign input_beats = frame_beats(length);
    assign new_end = address_edge_t'(first_address) + address_edge_t'(input_cells);
    assign active_begin = address_edge_t'(active.record.metadata.first_cell) + address_edge_t'(active.retired);
    assign active_end = address_edge_t'(active.record.metadata.first_cell) + address_edge_t'(active.record.metadata.cells);

    always_comb begin
        offered_chain = offered_addresses;
        offered_chain[0] = first_address;
        // RX publishes only fully committed chains. Already retired cells
        // may be reused, but no new chain aliases a pre-edge live cell.
        legal_chain = 1;
        if (PROFILE == 1) begin
            for (int index = 0; index < EXPLICIT_CELLS; index++) begin
                if (index < int'(input_cells)) begin
                    for (int peer = 0; peer < EXPLICIT_CELLS; peer++) begin
                        if (peer < index && offered_chain[index] == offered_chain[peer])
                            legal_chain = 0;
                        if (active.record.present && peer >= int'(active.retired) &&
                            peer < int'(active.record.metadata.cells) &&
                            offered_chain[index] == active.chain[peer])
                            legal_chain = 0;
                    end
                end
            end
        end else
            legal_chain = new_end <= address_edge_t'(N_CELL) &&
                (!active.record.present || new_end <= active_begin || address_edge_t'(first_address) >= active_end);
    end
    assign model_bind = rst_n && request_binding && !successor.record.present &&
        length >= 60 && length <= 16'(MAX_FRAME_BYTES) && legal_chain &&
        (!active.record.present || (active.beats <= beat_count_t'(tm_multi_fixed::BIND_REMAINING_BEATS) &&
            descriptor != active.record.desc));
    assign binding = '{model_bind, qid_t'(traffic_class), descriptor,
        '{'0, 16'h5a40, first_address, input_cells, length, '0, 1'b0}};
    assign requested = '{binding, input_beats, '0, '0, select_lifetime && !selected, data_token, offered_chain};
    assign has_active_reads = active.record.present && active.read_count < active.record.metadata.cells;
    assign has_successor_reads = successor.record.present && successor.read_count < successor.record.metadata.cells;
    assign read_owner = has_active_reads ? active : successor;
    assign expected_ref = '{address_of(read_owner, read_owner.read_count),
                            read_owner.record.desc, read_owner.read_count};
    // The independent RX contract supplies the stored successor of the
    // committed nonfinal cell. Check the physical lookup address separately.
    assign link_data = address_of(read_owner, read_owner.read_count + 1'b1);
    assign model_issue = rst_n && occupied < DATA_SLOTS && (has_active_reads || has_successor_reads) && grant_opportunity;
    assign model_eligible = rst_n && active.record.present && occupied != 0 && ordered[0].wait_edges == 0;
    assign model_take = model_eligible && ready;
    assign model_final = model_take && active.beats == 1;
    assign beats_sent = frame_beats(active.record.metadata.length) - active.beats;
    assign active_pending = credit_count_t'(active.read_count) - credit_count_t'(active.retired);

    always @(posedge clk) if (model_bind) begin
        if (MUTATION_NEIGHBOR == 1)
            for (int index = 0; index < EXPLICIT_CELLS; index++)
                if (index < int'(input_cells)) assume (!offered_chain[index][0]);
        if (MUTATION_NEIGHBOR == 2) assume (!traffic_class[0]);
    end
    assign model_retire = model_take && (model_final || beats_sent[2:0] == 7);

    always_comb begin
        active_after = active;
        successor_after = successor;
        if (model_issue) begin
            if (has_active_reads) active_after.read_count = active.read_count + 1'b1;
            else successor_after.read_count = successor.read_count + 1'b1;
        end
        if (model_take) active_after.beats = active.beats - 1'b1;
        if (model_retire) active_after.retired = active.retired + 1'b1;
        if (model_final) begin
            active_after = successor_after;
            successor_after = '0;
        end
        if (model_bind) begin
            if (!active.record.present || model_final) active_after = requested;
            else successor_after = requested;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active <= '0;
            successor <= '0;
            selected <= 0;
            occupied <= 0;
            oldest_slot <= 0;
            ordered <= '0;
            token_pipe <= '0;
            retired_seen <= 0;
            previous_desc <= '0;
            previous_token <= 0;
            completed_lifetimes <= 0;
        end else begin
            active <= active_after;
            successor <= successor_after;
            if (model_bind && requested.watched) selected <= 1;
            if (model_final) begin
                retired_seen <= 1;
                previous_desc <= active.record.desc;
                previous_token <= active.token;
                if (completed_lifetimes != 3) completed_lifetimes <= completed_lifetimes + 1'b1;
            end
            occupied <= occupied + 3'(model_issue) - 3'(model_retire);
            if (model_retire)
                oldest_slot <= oldest_slot == data_slot_t'(DATA_SLOTS-1) ? '0 : oldest_slot + 1'b1;
            for (int entry = 0; entry < DATA_SLOTS; entry++) begin
                if (model_issue && entry == int'(occupied)-int'(model_retire))
                    ordered[entry] <= '{expected_ref, AGE_W'(MEM_RD_LATENCY), read_owner.watched, read_owner.token};
                else if (entry + int'(model_retire) < DATA_SLOTS) begin
                    ordered[entry] <= ordered[entry + int'(model_retire)];
                    if (ordered[entry + int'(model_retire)].wait_edges != 0)
                        ordered[entry].wait_edges <= ordered[entry + int'(model_retire)].wait_edges - 1'b1;
                end else ordered[entry] <= '0;
            end
            token_pipe[0] <= read_owner.token;
            for (int index = 1; index < MEM_RD_LATENCY; index++) token_pipe[index] <= token_pipe[index-1];
        end
    end

    tm_frame_slots #(.DATA_W(DATA_W), .MAX_FRAME_BYTES(MAX_FRAME_BYTES), .binding_t(queue_binding_t)) frames (
        .clk, .rst_n, .running(rst_n), .accept(feedback), .binding, .window, .slot_control(controls),
        .slot_capture(), .slots(), .active_index, .active_owner(actual_active), .next_owner(actual_successor), .remaining
    );
    for (genvar slot = 0; slot < FRAME_SLOTS; slot++) assign writes[slot] = controls[slot].write;
    tm_tx_reader #(.binding_t(queue_binding_t), .cell_id_t(cell_id_t), .cell_count_t(cell_count_t), .tx_cell_t(tx_cell_t)) reader (
        .clk, .rst_n, .enabled(rst_n), .has_credit(credit), .issue(reader_eligible && grant_opportunity), .active_index,
        .binding_write(writes), .binding, .active_owner(actual_active), .next_owner(actual_successor),
        .next_link(link_data), .eligible(reader_eligible), .lookup, .selected_cell(read_ref)
    );
    tm_tx_routes #(.LATENCY(MEM_RD_LATENCY), .tx_id_t(logic)) routes (
        .clk, .rst_n, .issue_enable(reader_eligible && grant_opportunity), .issue_egress(1'b0),
        .issue_slot(selected_slot), .due_enable(due), .due_egress(), .due_slot
    );
    assign ram_token = token_pipe[MEM_RD_LATENCY-1];
    tm_tx_slots #(.payload_t(logic), .tx_cell_t(tx_cell_t)) slots (
        .clk, .rst_n, .issue(reader_eligible && grant_opportunity), .capture(due), .retire(cell_final),
        .capture_slot(due_slot), .issue_cell(read_ref), .capture_data(ram_token), .has_credit(credit),
        .head_buffered, .issue_slot(selected_slot), .head_cell(physical_head), .head_data(head_token)
    );
    tm_tx_serializer #(.DATA_W(DATA_W), .CELL_W(CELL_W), .offer_t(egress_t), .metadata_t(queue_metadata_t),
        .class_id_t(class_id_t), .tx_id_t(tx_id_t), .beat_count_t(beat_count_t)) serializer (
        .clk, .rst_n, .eligible(rst_n && actual_active.present && head_buffered), .ready,
        .payload({CELL_W{head_token}}), .metadata(actual_active.metadata), .traffic_class(class_id_t'(actual_active.qid)),
        .destination('0), .remaining, .offer, .accept(feedback), .cell_final
    );
    tm_tx_returns #(.N_TX(1), .cell_id_t(cell_id_t), .qid_t(qid_t), .desc_id_t(desc_id_t)) returns (
        .accepted_cell_final(cell_final), .accept(feedback), .cell_address(physical_head.address),
        .qid(actual_active.qid), .desc(physical_head.desc), .tx_present(cell_return),
        .tx_final(descriptor_return), .tx_cell(returned_cell), .tx_qid(returned_queue),
        .tx_desc(returned_descriptor)
    );

    always @(posedge clk) if (reset_samples == 2) begin
        a_reset: assert (rst_n || (!due && !offer.valid && !feedback.beat && !cell_final));
        if (rst_n) begin
            a_ring_bounds: assert (occupied <= DATA_SLOTS && oldest_slot < DATA_SLOTS);
            a_ring_tokens: assert (slots.consume == (DATA_SLOTS'(1) << oldest_slot) &&
                slots.insert == (DATA_SLOTS'(1) << wrap_slot(4'(oldest_slot)+4'(occupied))));
            a_cell_conservation: assert (credit_count_t'(occupied) ==
                active_pending + credit_count_t'(successor.read_count) &&
                int'(occupied) == $countones(physically_owned));
            a_owner_absence: assert ((!active.record.present ? active == '0 : 1'b1) &&
                (!successor.record.present ? successor == '0 : 1'b1));
            a_owner_separation: assert (!successor.record.present ||
                (active.record.present && active.record.desc != successor.record.desc &&
                 (successor.read_count == 0 || active.read_count == active.record.metadata.cells)));
            a_lifetime_selection: assert ((!active.watched || selected) && (!successor.watched || selected) &&
                !(active.watched && successor.watched));
            a_owner_progress: assert (active.retired <= active.read_count &&
                active.read_count <= active.record.metadata.cells &&
                successor.read_count <= successor.record.metadata.cells && successor.retired == 0 &&
                (!active.record.present || (active.beats != 0 && active.retired == cell_count_t'(beats_sent >> 3))) &&
                (!successor.record.present || active.record.present));
            a_serializer_position: assert (serializer.beat_index == (active.record.present ? beats_sent[2:0] : 3'd0));
            a_binding_window: assert (window == (!successor.record.present &&
                (!active.record.present || active.beats <= beat_count_t'(tm_multi_fixed::BIND_REMAINING_BEATS))));
            a_frame_order: assert (actual_active.present == active.record.present &&
                actual_successor.present == successor.record.present &&
                (!active.record.present || (actual_active == active.record && remaining == active.beats)) &&
                (!successor.record.present || actual_successor == successor.record));
            a_issue: assert (reader_eligible == (occupied < DATA_SLOTS && (has_active_reads || has_successor_reads)) &&
                (!model_issue || (lookup ==
                    (read_owner.read_count + 1'b1 < read_owner.record.metadata.cells))));
            a_issue_order: assert (!model_issue || read_ref == expected_ref);
            a_credit: assert (credit == (occupied < DATA_SLOTS) &&
                (!model_issue || selected_slot == wrap_slot(4'(oldest_slot)+4'(occupied))));
            a_presentation: assert (offer.valid == model_eligible);
            a_head_owner: assert (!model_eligible || (physical_head == ordered[0].cell_ref &&
                physical_head.desc == active.record.desc && physical_head.position == active.retired &&
                physical_head.address == address_of(active, active.retired) &&
                active.watched == ordered[0].watched && active.token == ordered[0].token &&
                offer.beat.data == {DATA_W{active.token}}));
            a_returns: assert (feedback.beat == model_take && feedback.frame_final == model_final && cell_final == model_retire);
            a_return_lifetime: assert (cell_return == model_retire && descriptor_return == model_final &&
                (!cell_return || (returned_cell == address_of(active, active.retired) &&
                 returned_queue == active.record.qid && returned_descriptor == active.record.desc)));
            a_promotion_issue: assert (!(model_final && model_issue) ||
                (!has_active_reads && successor.record.present));
            c_successor_prefetch: cover (model_issue && !has_active_reads && active.record.present && successor.watched);
            c_prefetched_promotion: cover (model_final && successor.record.present && successor.read_count != 0);
            c_address_reuse: cover (model_bind && active.watched && active.record.present && active.retired != 0 &&
                first_address == active.record.metadata.first_cell);
            c_descriptor_reuse: cover (retired_seen && model_bind && descriptor == previous_desc && data_token != previous_token);
            c_repeated_turnover: cover (completed_lifetimes == 3);
            c_reuse_after_reset: cover (reset_reuse_pending && model_bind &&
                descriptor == sampled_descriptor && first_address == sampled_address && data_token != sampled_token);
            c_promotion_while_issuing: cover (model_final && successor.record.present && model_issue);
            c_concurrent_issue_capture_retire: cover (model_issue && due && model_retire);
            c_conservation_neighbor: cover (model_retire && !physical_head.address[0]);
            c_ordering_neighbor: cover (model_issue && has_active_reads && successor.record.present &&
                !successor.record.qid[0]);
            if (PROFILE == 1)
                c_fragmented_lookup: cover (model_issue && lookup && link_data < expected_ref.address);
        end
        c_reset_outstanding: cover (!rst_n && sampled_issue);
    end

    for (genvar role = 0; role < FRAME_SLOTS; role++) begin : g_reader_state
        wire owner_t owner = role == 0 ? active : successor;
        wire slot_index_t bank = role == 0 ? active_index : ~active_index;
        wire cell_count_t position = owner.read_count == owner.record.metadata.cells && owner.read_count != 0 ?
            owner.read_count-1'b1 : owner.read_count;
        always @(posedge clk) if (reset_samples == 2 && rst_n && owner.record.present) begin
            a_frame_shape: assert (owner.record.metadata.length >= 60 &&
                owner.record.metadata.length <= 16'(MAX_FRAME_BYTES) &&
                owner.record.metadata.cells == frame_cells(owner.record.metadata.length) &&
                owner.beats != 0 && owner.beats <= frame_beats(owner.record.metadata.length) &&
                owner.retired < owner.record.metadata.cells);
            a_successor_unretired: assert (role == 0 ||
                (owner.retired == 0 && owner.beats == frame_beats(owner.record.metadata.length)));
            a_frame_bank_beats: assert (frames.beats[bank] == owner.beats);
            a_chain_root: assert (address_of(owner, '0) == owner.record.metadata.first_cell);
            a_walk_count: assert (reader.traversal[bank].position == owner.read_count);
            a_walk_address: assert (reader.traversal[bank].address ==
                address_of(owner, position));
        end
    end

    for (genvar slot = 0; slot < DATA_SLOTS; slot++) begin : g_ledger
        wire [2:0] position = wrap_slot(4'(slot+DATA_SLOTS)-4'(oldest_slot));
        wire is_active = credit_count_t'(slot) < active_pending;
        wire owner_t owner = is_active ? active : successor;
        wire cell_count_t ordinal = is_active ? active.retired + cell_count_t'(slot) :
            cell_count_t'(credit_count_t'(slot) - active_pending);
        assign physically_owned[slot] = slots.state[slot] != FREE;
        always @(posedge clk) if (reset_samples == 2 && rst_n) begin
            a_entry_owner: assert (slot >= occupied || (owner.record.present && ordinal < owner.read_count &&
                ordered[slot].cell_ref == {address_of(owner, ordinal), owner.record.desc, ordinal} &&
                ordered[slot].watched == owner.watched && ordered[slot].token == owner.token));
            a_entry_age: assert (slot >= occupied || ordered[slot].wait_edges <= AGE_W'(MEM_RD_LATENCY));
            a_slot_lifetime: assert (slots.state[slot] == (position >= occupied ? FREE :
                ordered[position].wait_edges == 0 ? BUFFERED : OUTSTANDING));
            a_slot_identity: assert (position >= occupied || slots.cell_ref[slot] == ordered[position].cell_ref);
            a_slot_payload: assert (position >= occupied || ordered[position].wait_edges != 0 ||
                slots.payload[slot] == ordered[position].token);
        end
        if (slot != 0) begin : g_age_order
            always @(posedge clk) if (reset_samples == 2 && rst_n)
                a_entry_age_order: assert (slot >= occupied || ordered[slot-1].wait_edges == 0 ||
                    ordered[slot-1].wait_edges < ordered[slot].wait_edges);
        end
    end

    if (PROFILE == 1) begin : g_fragments
        for (genvar i = 0; i < EXPLICIT_CELLS; i++) begin : g_cell
            for (genvar j = 0; j < EXPLICIT_CELLS; j++) begin : g_peer
                always @(posedge clk) if (reset_samples == 2 && rst_n) begin
                    a_chain_separation: assert (!(successor.record.present && i >= active.retired &&
                        i < active.record.metadata.cells && j < successor.record.metadata.cells) ||
                        active.chain[i] != successor.chain[j]);
                    if (j < i) begin
                        a_active_chain_unique: assert (!active.record.present || i >= active.record.metadata.cells ||
                            active.chain[i] != active.chain[j]);
                        a_successor_chain_unique: assert (!successor.record.present ||
                            i >= successor.record.metadata.cells || successor.chain[i] != successor.chain[j]);
                    end
                end
            end
        end
    end

    for (genvar stage = 0; stage < MEM_RD_LATENCY; stage++) begin : g_response
        localparam int WAIT = MEM_RD_LATENCY-stage;
        wire [DATA_SLOTS-1:0] match_age;
        for (genvar entry = 0; entry < DATA_SLOTS; entry++) begin : g_entry
            assign match_age[entry] = entry < occupied && ordered[entry].wait_edges == AGE_W'(WAIT);
            always @(posedge clk) if (reset_samples == 2 && rst_n && match_age[entry])
                a_response_owner: assert (routes.route[stage].slot == wrap_slot(4'(oldest_slot)+4'(entry)) &&
                    token_pipe[stage] == ordered[entry].token);
        end
        always @(posedge clk) if (reset_samples == 2 && rst_n)
            a_response_valid: assert (routes.route[stage].valid == (|match_age));
    end
endmodule
