// Include after the shared geometry. Queue and descriptor indices supply ownership.
`ifdef TM_MULTI_ANSI_TYPES
`define TM_MULTI_QUEUE_TYPE_END ,
`else
`define TM_MULTI_QUEUE_TYPE_END ;
`endif

localparam type queue_metadata_t = struct packed {
    rx_id_t source;
    tm_multi_fixed::opaque_tag_t tag_value;
    cell_id_t first_cell;
    cell_count_t cells;
    logic [15:0] length;
    logic [1:0] original_ecn;
    logic mark_request;
} `TM_MULTI_QUEUE_TYPE_END

localparam type queue_publication_t = struct packed {
    logic present;
    qid_t qid;
    desc_id_t desc;
    queue_metadata_t metadata;
} `TM_MULTI_QUEUE_TYPE_END

localparam type queue_head_t = struct packed {
    logic present;
    desc_id_t desc;
    queue_metadata_t metadata;
} `TM_MULTI_QUEUE_TYPE_END

localparam type queue_binding_t = queue_publication_t `TM_MULTI_QUEUE_TYPE_END

localparam type queue_dispatch_t = struct packed {
    logic present;
    qid_t qid;
    desc_id_t desc;
}
`ifndef TM_MULTI_ANSI_TYPES
;
`endif
`undef TM_MULTI_QUEUE_TYPE_END
