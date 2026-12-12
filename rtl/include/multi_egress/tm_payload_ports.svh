// Include after the common geometry in a parameter list or a module body.
`ifdef TM_MULTI_ANSI_TYPES
`define TM_PAYLOAD_TYPE_END ,
`else
`define TM_PAYLOAD_TYPE_END ;
`endif
localparam type payload_read_t = struct packed {
    logic enable;
    cell_id_t address;
} `TM_PAYLOAD_TYPE_END
localparam type payload_write_t = struct packed {
    logic enable;
    cell_id_t address;
    cell_payload_t data;
} `TM_PAYLOAD_TYPE_END
`undef TM_PAYLOAD_TYPE_END
