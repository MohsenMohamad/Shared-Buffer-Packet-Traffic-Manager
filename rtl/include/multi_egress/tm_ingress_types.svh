// Include after the shared geometry and payload/queue port types.
localparam int STATUS_DEPTH = tm_multi_fixed::RX_DISPOSITION_DEPTH,
localparam type status_slot_t = logic [$clog2(STATUS_DEPTH)-1:0],
localparam type admission_policy_t = struct packed {
    cell_count_t limit;
    cell_count_t minimum;
    logic [12:0] alpha;
    logic ecn_enable;
    cell_count_t ecn_threshold;
},
localparam type capture_entry_t = struct packed {
    logic first;
    tm_multi_fixed::stream_beat_t beat;
    tm_multi_fixed::ingress_metadata_t metadata;
},
localparam type header_candidate_t = struct packed {
    logic eligible;
    logic malformed;
    logic stage_room;
    tm_multi_fixed::ingress_metadata_t metadata;
},
localparam type admission_decision_t = struct packed {
    logic present;
    rx_id_t ingress;
    tm_multi_fixed::ingress_metadata_t metadata;
    tm_multi_fixed::admission_result_t result;
    tm_multi_fixed::disposition_code_t reason;
    logic route_valid;
    qid_t qid;
    cell_count_t requested;
},
localparam type receive_owner_t = struct packed {
    desc_id_t desc;
    qid_t qid;
    cell_count_t cells;
},
localparam type staged_cell_t = struct packed {
    status_slot_t slot;
    cell_count_t position;
    logic final_cell;
},
localparam type abort_context_t = struct packed {
    logic pending;
    status_slot_t slot;
    receive_owner_t owner;
    cell_id_t head;
    cell_count_t remaining;
}
