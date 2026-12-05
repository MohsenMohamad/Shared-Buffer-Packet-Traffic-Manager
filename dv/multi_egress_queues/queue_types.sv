package queue_types;
    import tm_multi_fixed::*;
`ifdef QUEUE_SMALL
    localparam int PROFILE = SMALL;
`else
    localparam int PROFILE = PRIMARY;
`endif
    localparam int N_RX = PROFILE == SMALL ? 2 : 4;
    localparam int N_TX = PROFILE == SMALL ? 2 : 4;
    localparam int N_CLASS = CLASS_COUNT;
    localparam int CELL_W = 512;
    localparam int N_CELL = PROFILE == SMALL ? 16 : 1024;
    localparam int N_DESC = PROFILE == SMALL ? 8 : 256;
    localparam int MAX_FRAME_BYTES = PROFILE == SMALL ? 192 : 1536;
    `include "tm_multi_types.svh"

    typedef struct packed {
        logic valid;
        qid_t qid;
    } selection_t;

    typedef struct packed {
        desc_count_t depth;
        publication_t head;
    } queue_view_t;

    typedef struct packed {
        logic [N_Q-1:0] active;
        queue_view_t [N_Q-1:0] queue_state;
    } queue_views_t;

    typedef selection_t [N_TX-1:0] selections_t;

    // Caller actions at the semantic boundary. A retirement grant here models
    // a cell-last beat already accepted elsewhere in the integrated design.
    typedef struct packed {
        admission_t admission;
        publication_t publication;
        selections_t selected;
        cell_returns_t tx_retire;
        abort_mark_t abort_mark;
        cleanup_t cleanup;
    } caller_t;

    typedef struct packed {
        logic reset_n;
        logic [31:0] cycle;
        epoch_t epoch;
        selections_t selected;
        publication_t published;
        queue_views_t before_edge;
`ifdef QUEUE_PRODUCTION
        publication_t [N_TX-1:0] binding_commit;
`endif
        edge_batch_t events;
        queue_views_t after_edge;
    } observed_t;

`ifdef QUEUE_COMPACT_PREPARATION
    `include "queue_compact_types.svh"
`endif

    typedef enum int {
        LEGAL, BYPASS, LOST_EXCHANGE, WRONG_SUCCESSOR, DROPPED_HIGH_LANE,
        STALE_METADATA, ACTIVE_DRIFT, SAMPLE, RESET_STATE, OLD_HEAD, DISPATCH,
        HEAD_IDENTITY, DEPTH, LIFETIME, TX_SLOT, BINDING_METADATA,
        WRONG_EGRESS, WRONG_DESCRIPTOR, PUBLICATION_COMMIT, ADMISSION,
        NO_SAMPLE, DUPLICATE_SAMPLE, RESET_COMMIT, EARLY_REUSE, MISSING_CELL_RETURN
    } detector_t;

    typedef enum logic [2:0] { FREE, RECEIVING, QUEUED, TRANSMITTING, ABORTING } phase_t;

    function automatic int lane_of(qid_t qid);
        return int'(qid) / N_CLASS;
    endfunction
endpackage

interface queue_observation_if(input logic clk);
    import queue_types::*;
    logic reset_n = 0;
    tm_multi_fixed::epoch_t epoch = 0;
    selections_t selected;
    publication_t published;
    queue_views_t views;
    edge_batch_t batch;
`ifdef QUEUE_COMPACT_PREPARATION
    compact_publication_t compact_offered;
    compact_views_t compact_views;
    compact_commits_t compact_commits;
    modeled_actions_t modeled;
`endif
`ifdef QUEUE_PRODUCTION
    publication_t [N_TX-1:0] binding_commit;
`endif
endinterface
