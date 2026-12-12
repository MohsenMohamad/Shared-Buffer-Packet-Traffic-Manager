`include "tm_payload_ports.svh"
`ifdef TM_MULTI_ANSI_TYPES
`define TM_PAYLOAD_TYPE_END ,
`else
`define TM_PAYLOAD_TYPE_END ;
`endif
// Packet presentation uses the production stream record. The archival
// tagged fixture retains its original declaration independently.
localparam type egress_t = struct packed {
    logic valid;
    tm_multi_fixed::stream_beat_t beat;
    rx_id_t source;
    tx_id_t destination;
    class_id_t traffic_class;
    logic [15:0] length;
    tm_multi_fixed::opaque_tag_t tag_value;
    logic [1:0] original_ecn;
    logic mark_request;
} `TM_PAYLOAD_TYPE_END
localparam type cell_append_t = struct packed {
    logic enable;
    cell_id_t predecessor;
    cell_id_t successor;
} `TM_PAYLOAD_TYPE_END
localparam type cell_lookup_t = struct packed {
    logic enable;
    cell_id_t address;
} `TM_PAYLOAD_TYPE_END
localparam type tx_cell_t = struct packed {
    cell_id_t address;
    desc_id_t desc;
    cell_count_t position;
} `TM_PAYLOAD_TYPE_END
localparam type tx_issue_t = struct packed {
    logic enable;
    tx_id_t egress;
    tm_memory_tx_pkg::data_slot_t slot;
    tx_cell_t cell_ref;
} `TM_PAYLOAD_TYPE_END
localparam type tx_capture_t = struct packed {
    logic enable;
    tx_id_t egress;
    tm_memory_tx_pkg::data_slot_t slot;
    cell_payload_t data;
}
`ifndef TM_MULTI_ANSI_TYPES
;
`endif
`undef TM_PAYLOAD_TYPE_END
