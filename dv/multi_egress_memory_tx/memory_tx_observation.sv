package memory_tx_observation_pkg;
    import memory_tx_model_pkg::*;

    typedef enum int {
        DIRECTED, MIXED, SATURATED, SINGLE_EGRESS, SPARSE, RESET_FOCUSED
    } workload_t;

    typedef enum int {NO_FAULT, WRITE_BYTE_FAULT, WRITE_ADDRESS_FAULT, LIVE_CELL_FAULT}
        write_fault_t;

    typedef struct packed {
        logic enable;
        cell_id_t address;
        cell_data_t data;
    } ram_write_t;

    typedef struct packed {
        logic override_idle;
        cell_data_t idle_data;
    } ram_pins_t;

    typedef struct packed {
        logic connected, reserve, capture, retire;
        slot_t before_edge, after_edge;
        slot_t reservation;
        cell_data_t write_data;
    } physical_slot_t;

    typedef physical_slot_t [MAX_PORTS-1:0][SLOT_COUNT-1:0] physical_slots_t;

    typedef struct packed {
        logic connected;
        logic read_enable;
        cell_id_t read_address;
        logic append_enable;
        cell_id_t predecessor, successor;
        logic tx_lookup_enable;
        cell_id_t tx_lookup_address;
        logic abort_requested;
        cell_id_t abort_address;
        cell_id_t settled_link;
    } physical_memory_t;

    typedef struct packed {
        logic write_enable, clear_enable;
        logic destination;
        binding_t before_edge, after_edge, write_data;
        logic [7:0] beats_before, beats_after;
    } physical_frame_t;

    typedef struct packed {
        logic connected;
        logic active_before, active_after;
        accept_t feedback;
        physical_frame_t [1:0] slots;
    } physical_lane_t;

    typedef physical_lane_t [MAX_PORTS-1:0] physical_frames_t;

    typedef struct packed {
        logic [MAX_PORTS-1:0] reserve;
        logic [MAX_PORTS-1:0][10:0] cells;
        logic [MAX_PORTS-1:0][3:0] qid;
        logic [10:0] cleanup_release;
    } pool_request_t;

    typedef struct packed {
        logic [10:0] cells, unreserved, reserved;
        logic [8:0] descriptors;
        logic [15:0][10:0] held;
    } pool_credits_t;

    typedef struct packed {
        logic connected, ready, write_offer, write_accept;
        cell_id_t write_id;
        logic [MAX_PORTS-1:0][7:0] grant_desc;
        pool_request_t request;
        pool_credits_t before_edge, after_edge;
    } pool_pins_t;

    typedef struct packed {
        binding_t [MAX_PORTS-1:0] arrivals;
        binding_t publication;
        ram_write_t ram_write;
        logic [6:0] valid_bytes;
        write_fault_t planted;
        logic [MAX_PORTS-1:0] service_staged;
    } upstream_observation_t;

    localparam int RANDOM_BIN_COUNT = 48;
    localparam int SERVICE_WARMUP = 2048;
    localparam int SERVICE_EDGES = 9216;
    typedef bit [RANDOM_BIN_COUNT-1:0] random_bins_t;
    typedef bit [255:0] directed_bins_t;
endpackage
