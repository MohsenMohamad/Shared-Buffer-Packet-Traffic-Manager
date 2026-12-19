package ingress_transport_pkg;
    import ingress_raw_pkg::*;

    localparam int DATA_SLOTS = tm_memory_tx_pkg::DATA_SLOTS;
    localparam int MAX_PACKET_CELLS = 24;

    typedef bit [PORTS-1:0][DATA_SLOTS-1:0] slot_mask_t;
    typedef logic [PORTS-1:0][DATA_SLOTS-1:0][1:0] slot_state_view_t;

    typedef struct packed {
        bit present;
        int unsigned port, slot, descriptor, position, address;
    } read_record_t;

    typedef struct packed {
        bit present;
        int unsigned port, slot;
        logic [511:0] data;
    } capture_record_t;

    typedef struct packed {
        bit read_enable;
        int unsigned read_address;
        read_record_t issue;
        capture_record_t capture;
        lookup_t link;
        slot_mask_t reserved, captured, retired;
        slot_state_view_t old_slots, settled_slots;
        logic [511:0] stored_capture_data;
        bit [PORTS-1:0] accepted, accepted_final;
    } transport_edge_t;

endpackage

interface ingress_transport_if;
    ingress_transport_pkg::transport_edge_t pins;
endinterface
