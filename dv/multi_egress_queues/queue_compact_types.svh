    typedef struct packed {
        rx_id_t ingress;
        logic [15:0] tag_value;
        cell_id_t first_cell;
        cell_count_t cells;
        logic [15:0] length;
        logic [1:0] original_ecn;
        logic mark_request;
    } compact_metadata_t;

    typedef struct packed {
        logic present;
        qid_t qid;
        desc_id_t desc;
        compact_metadata_t metadata;
    } compact_publication_t;

    typedef struct packed {
        logic present;
        desc_id_t desc;
        compact_metadata_t metadata;
    } compact_head_t;

    typedef struct packed {
        logic present;
        qid_t qid;
        desc_id_t desc;
    } compact_dispatch_t;

    typedef compact_publication_t compact_binding_t;
    typedef compact_dispatch_t [N_TX-1:0] compact_dispatches_t;
    typedef compact_binding_t [N_TX-1:0] compact_bindings_t;

    typedef struct packed {
        logic [N_Q-1:0] active;
        desc_count_t [N_Q-1:0] depth;
        compact_head_t [N_Q-1:0] heads;
    } compact_views_t;

    typedef struct packed {
        logic present;
        rx_id_t ingress;
        tm_multi_fixed::ingress_metadata_t header;
    } modeled_capture_t;

    typedef struct packed {
        logic present;
        logic [1:0] result;
        rx_id_t ingress;
        tm_multi_fixed::ingress_metadata_t header;
        logic qid_valid;
        qid_t qid;
        desc_id_t desc;
        cell_count_t reserved;
    } modeled_admission_t;

    typedef struct packed {
        logic present;
        desc_id_t desc;
        cell_id_t first_cell;
        cell_count_t cells;
        logic mark_enabled;
        cell_count_t mark_threshold;
    } modeled_final_write_t;

    typedef struct packed {
        logic present;
        desc_id_t desc;
    } modeled_id_t;

    typedef struct packed {
        logic present;
        desc_id_t desc;
        cell_count_t credit;
    } modeled_cleanup_t;

    typedef struct packed {
        logic present;
        rx_id_t ingress;
        desc_id_t desc;
        cell_count_t credit;
    } modeled_abort_t;

    typedef struct packed {
        logic present;
        desc_id_t desc;
        cell_id_t address;
        logic cell_last;
        logic frame_last;
    } modeled_tx_t;

    typedef struct packed {
        logic present;
        desc_id_t desc;
        cell_id_t address;
    } modeled_cell_return_t;

    typedef struct packed {
        modeled_capture_t capture;
        modeled_admission_t admission;
        modeled_final_write_t final_write;
        modeled_abort_t abort_mark;
        modeled_cleanup_t cleanup;
        modeled_tx_t [N_TX-1:0] tx_accepted;
        modeled_cell_return_t [N_TX-1:0] cell_returned;
        modeled_id_t [N_TX:0] desc_returned;
    } modeled_actions_t;

    typedef struct packed {
        logic valid;
        logic [31:0] commit_cycle;
        compact_publication_t appended;
        compact_bindings_t bindings;
        compact_dispatches_t dispatches;
        compact_views_t settled;
    } compact_commits_t;

    typedef struct packed {
        logic reset_n;
        logic [31:0] cycle;
        epoch_t epoch;
        selections_t selected;
        modeled_actions_t modeled;
        compact_publication_t offered;
        compact_views_t before_edge;
        compact_commits_t commits;
    } compact_observed_t;
