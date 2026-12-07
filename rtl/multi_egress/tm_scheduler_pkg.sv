package tm_scheduler_pkg;
    localparam int FRAME_SLOTS = tm_multi_fixed::TX_FRAME_SLOTS;

    typedef logic [15:0] frame_length_t;
    typedef logic [12:0] quantum_t;
    typedef logic [31:0] balance_t;
    typedef logic [$clog2(FRAME_SLOTS)-1:0] slot_index_t;

    typedef struct packed {
        logic enabled;
        logic [19:0] rate;
        logic [15:0] capacity;
    } bucket_config_t;

    typedef struct packed {
        quantum_t quantum;
        bucket_config_t bucket;
    } queue_schedule_t;

    typedef struct packed {
        tm_multi_fixed::schedule_mode_t mode;
        logic [1:0] strict_class;
        bucket_config_t bucket;
    } port_schedule_t;

    typedef struct packed {
        logic beat;
        logic frame_final;
    } tx_accept_t;

    typedef struct packed {
        logic clear;
        logic write;
        slot_index_t destination;
    } slot_control_t;
endpackage
