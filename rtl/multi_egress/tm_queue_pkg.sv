package tm_queue_pkg;
    typedef struct packed {
        logic present;
        logic [1:0] traffic_class;
    } selection_t;
endpackage
