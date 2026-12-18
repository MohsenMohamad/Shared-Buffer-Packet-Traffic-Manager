package ingress_raw_pkg;
    import tm_multi_fixed::*;

    // The sampler retains physical indices. Wider observation fields let the
    // scoreboard validate values before using them as indices.
    localparam int PORTS = 4;
    localparam int QUEUES = 16;
    localparam int CELLS = 1024;
    localparam int DESCS = 256;

    typedef struct packed {
        bit dynamic_policy;
        logic [QUEUES-1:0][10:0] limit, minimum, threshold;
        logic [QUEUES-1:0][12:0] alpha;
        logic [QUEUES-1:0] ecn_enable;
    } policy_t;

    typedef struct packed {
        int unsigned physical_free, unreserved, reserved_free, free_desc;
        logic [QUEUES-1:0][10:0] held;
    } pool_t;

    typedef struct packed {
        bit present;
        int unsigned ingress_port;
        ingress_metadata_t header;
        bit route_valid;
        int unsigned qid, demand;
        logic [1:0] result;
        disposition_code_t reason;
    } decision_t;

    typedef struct packed {
        bit present;
        int unsigned qid, cells, descriptor;
    } reservation_t;

    typedef struct packed {
        bit present;
        int unsigned address;
        logic [511:0] data;
    } write_t;

    typedef struct packed {
        bit present;
        int unsigned predecessor, successor;
    } append_t;

    typedef struct packed {
        bit present;
        int unsigned ingress_port, descriptor, position;
        bit final_cell, canceled;
    } write_grant_t;

    typedef struct packed {
        bit present;
        int unsigned ingress_port, descriptor, qid, first_cell, cells;
        logic [15:0] length, tag_value;
        logic [1:0] original_ecn;
        bit mark;
    } publication_t;

    typedef struct packed {
        bit present;
        int unsigned descriptor, qid, reserved_cells, assigned_cells, chain_head;
    } abort_t;

    typedef struct packed {
        bit present;
        bit has_cell, done;
        int unsigned cell_id, descriptor, qid, released;
    } return_t;

    typedef struct packed {
        bit present;
        int unsigned address, successor;
    } lookup_t;

    typedef struct packed {
        int unsigned admit_cursor, write_cursor, cleanup_cursor;
        logic [PORTS-1:0][1:0] capture_depth;
        logic [PORTS-1:0][2:0] stage_depth;
        logic [PORTS-1:0][3:0] status_depth;
        logic [PORTS-1:0][2:0] status_head, status_tail;
        logic [PORTS-1:0] assembling, draining, cleanup_pending;
        bit publication_pending, initialized, running;
        pool_t pool;
    } state_t;

    typedef struct packed {
        longint unsigned pre_edge, settled_edge;
        bit reset_assertion, rst_n, run_enable;
        policy_t policy;
        state_t old, settled;
        ingress_t [PORTS-1:0] offered, popped;
        logic [PORTS-1:0] ready, capture, pop, first, discard;
        logic [PORTS-1:0] assembly_write, assembly_close, invalidate;
        logic [PORTS-1:0] status_insert, status_pop;
        logic [PORTS-1:0][7:0] status_ready_write;
        disposition_t [PORTS-1:0] pulse;
        decision_t [PORTS-1:0] decision;
        reservation_t [PORTS-1:0] reserve, installed_owner;
        logic [PORTS-1:0] rank_valid;
        logic [PORTS-1:0][7:0] rank_id;
        write_grant_t write_grant;
        bit write_offer, write_accept, staged_remove;
        int unsigned write_id;
        write_t committed_write, ram_write;
        append_t committed_append, link_append;
        publication_t final_record, publication, queue_append;
        abort_t [PORTS-1:0] abort_mark;
        bit cleanup_grant;
        int unsigned cleanup_ingress;
        lookup_t cleanup_lookup;
        return_t cleanup;
        return_t [PORTS:0] pool_return;
    } edge_t;
endpackage
