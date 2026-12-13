package tm_memory_tx_pkg;
    localparam int DATA_SLOTS = tm_multi_fixed::TX_PREFETCH_CELLS;
    typedef logic [$clog2(DATA_SLOTS)-1:0] data_slot_t;
    typedef enum logic [1:0] {FREE, OUTSTANDING, BUFFERED} slot_state_t;
endpackage
