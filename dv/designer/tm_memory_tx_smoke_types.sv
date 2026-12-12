package tm_memory_tx_smoke_types;
    import tm_memory_tx_pkg::*;
    import tm_scheduler_pkg::*;

    localparam int PROFILE = `TM_SMOKE_PROFILE;
    localparam int MEM_RD_LATENCY = `TM_SMOKE_LATENCY;
    localparam int N_TX = PROFILE == tm_multi_fixed::SMALL ? 2 : 4;
    localparam int N_RX = N_TX;
    localparam int N_CLASS = tm_multi_fixed::CLASS_COUNT;
    localparam int N_CELL = PROFILE == tm_multi_fixed::SMALL ? 16 : 1024;
    localparam int N_DESC = PROFILE == tm_multi_fixed::SMALL ? 8 : 256;
    localparam int MAX_FRAME_BYTES = PROFILE == tm_multi_fixed::SMALL ? 192 : 1536;
    localparam int DATA_W = 64;
    localparam int CELL_W = 512;

`define TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_types.svh"
`undef TM_MULTI_GEOMETRY_ONLY
`include "tm_multi_queue_types.svh"
`include "tm_payload_types.svh"
    typedef logic [$clog2((MAX_FRAME_BYTES+7)/8+1)-1:0] beat_count_t;

    typedef struct packed {
        bit rst_n, initialized, run_enable, service, random_work;
        logic [N_TX-1:0] ready;
        payload_write_t write_command;
        cell_append_t append;
        cell_lookup_t abort_lookup;
        queue_publication_t publication;
    } drive_t;

    typedef struct packed {
        bit running;
        queue_binding_t [N_TX-1:0] active, next_owner;
        beat_count_t [N_TX-1:0] remaining;
    } owners_t;

    typedef struct packed {
        drive_t drive;
        owners_t old_state, settled;
        queue_binding_t [N_TX-1:0] binding;
        egress_t [N_TX-1:0] egress;
        tx_accept_t [N_TX-1:0] accepted;
        payload_read_t read_command;
        payload_write_t write_command;
        tx_issue_t issue;
        tx_capture_t capture;
        cell_append_t append;
        cell_lookup_t tx_lookup, abort_lookup;
        cell_id_t tx_next, abort_next;
        logic [N_TX-1:0] tx_present, tx_final;
        cell_id_t [N_TX-1:0] tx_cell;
        qid_t [N_TX-1:0] tx_qid;
        desc_id_t [N_TX-1:0] tx_desc;
    } edge_t;
endpackage

interface tm_memory_tx_smoke_if;
    import tm_memory_tx_smoke_types::*;
    bit clk, sampling;
    drive_t drive;
    owners_t owners;
    edge_t events;
    always #5ns clk = ~clk;
endinterface
