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
        binding_t [MAX_PORTS-1:0] arrivals;
        binding_t publication;
        ram_write_t ram_write;
        logic [6:0] valid_bytes;
        write_fault_t planted;
    } upstream_observation_t;

    localparam int RANDOM_BIN_COUNT = 48;
    typedef bit [RANDOM_BIN_COUNT-1:0] random_bins_t;
    typedef bit [255:0] directed_bins_t;
endpackage
