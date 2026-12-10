package tm_scheduler_smoke_types;
    import tm_scheduler_pkg::*;
    localparam int PROFILE = `TM_SCHEDULER_SMOKE_PROFILE;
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
    typedef logic [$clog2((MAX_FRAME_BYTES+7)/8+1)-1:0] beat_count_t;

    typedef queue_binding_t [N_TX-1:0] lanes_t;
    typedef queue_binding_t [N_TX-1:0][FRAME_SLOTS-1:0] slots_t;

    typedef struct packed {
        logic rst_n, run_enable, service, random_work;
        queue_schedule_t [N_Q-1:0] queue_config;
        port_schedule_t [N_TX-1:0] port_config;
        tx_accept_t [N_TX-1:0] accept;
        queue_publication_t publication;
    } drive_t;

    typedef struct packed {
        logic running;
        logic [N_TX-1:0] current_valid;
        queue_head_t [N_Q-1:0] heads;
        desc_count_t [N_Q-1:0] depth;
        logic [N_Q-1:0] active, visit_open;
        deficit_t [N_Q-1:0] deficit;
        balance_t [N_Q-1:0] queue_balance;
        balance_t [N_TX-1:0] port_balance;
        class_id_t [N_TX-1:0] cursor;
        slot_index_t [N_TX-1:0] active_index;
        lanes_t active_owner, next_owner;
        slots_t slots;
        beat_count_t [N_TX-1:0] remaining;
    } state_t;

    typedef struct packed {
        drive_t pins;
        state_t old_state, settled;
        queue_publication_t published;
        queue_dispatch_t [N_TX-1:0] dispatched;
        tm_queue_pkg::selection_t [N_TX-1:0] selection;
        lanes_t binding;
        slots_t capture;
        slot_control_t [N_TX-1:0][FRAME_SLOTS-1:0] controls;
        logic [N_TX-1:0] window, new_park;
    } edge_t;

    function automatic state_t normalized(state_t state);
        foreach (state.heads[q])
            if (!state.heads[q].present)
                state.heads[q] = '0;
        foreach (state.active_owner[e]) begin
            if (!state.active_owner[e].present)
                state.active_owner[e] = '0;
            if (!state.next_owner[e].present)
                state.next_owner[e] = '0;
            for (int slot = 0; slot < FRAME_SLOTS; slot++)
                if (!state.slots[e][slot].present)
                    state.slots[e][slot] = '0;
        end
        return state;
    endfunction
endpackage

interface tm_scheduler_smoke_if;
    import tm_scheduler_smoke_types::*;
    bit clk, sampling;
    drive_t pins;
    state_t state;
    edge_t events;
    always #5ns clk = !clk;
endinterface
