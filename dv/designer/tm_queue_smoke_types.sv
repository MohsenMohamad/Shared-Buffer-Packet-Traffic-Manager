package tm_queue_smoke_types;
    localparam int PROFILE = `TM_QUEUE_SMOKE_PROFILE;
    localparam int N_RX = PROFILE == tm_multi_fixed::SMALL ? 2 : 4;
    localparam int N_TX = N_RX;
    localparam int N_CLASS = tm_multi_fixed::CLASS_COUNT;
    localparam int N_CELL = PROFILE == tm_multi_fixed::SMALL ? 16 : 1024;
    localparam int N_DESC = PROFILE == tm_multi_fixed::SMALL ? 8 : 256;
    localparam int MAX_FRAME_BYTES = PROFILE == tm_multi_fixed::SMALL ? 192 : 1536;
    localparam int CELL_W = 512;
`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"

    typedef queue_binding_t [N_TX-1:0] frames_t;
    typedef struct packed {
        logic rst_n;
        queue_publication_t publication;
        tm_queue_pkg::selection_t [N_TX-1:0] select_head;
        frames_t retire;
    } drive_t;

    typedef struct packed {
        drive_t pins;
        queue_publication_t published;
        queue_dispatch_t [N_TX-1:0] dispatched;
        frames_t binding;
        queue_head_t [N_Q-1:0] heads;
        desc_count_t [N_Q-1:0] depth;
        logic [N_Q-1:0] active;
    } edge_t;
endpackage

interface tm_queue_smoke_if;
    import tm_queue_smoke_types::*;

    bit clk;
    bit sampling;
    drive_t pins;
    queue_publication_t published;
    queue_dispatch_t [N_TX-1:0] dispatched;
    frames_t binding;
    queue_head_t [N_Q-1:0] heads;
    desc_count_t [N_Q-1:0] depth;
    logic [N_Q-1:0] active;
    always #5ns clk = !clk;
endinterface
