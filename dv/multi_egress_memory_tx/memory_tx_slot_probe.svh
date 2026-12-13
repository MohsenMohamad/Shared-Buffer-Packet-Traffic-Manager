    assign grant_pins = `TX_CONTROLLER.grant;
    assign arbiter_cursor = `TX_CONTROLLER.arbiter.cursor;
    for (genvar lane = 0; lane < N_TX; lane++) begin : g_observe
        for (genvar slot = 0; slot < SLOT_COUNT; slot++) begin : g_slot
            assign bus.physical_slots[lane][slot] = '{
                connected: 1'b1,
                reserve: `TX_CONTROLLER.g_tx[lane].slots.g_slot[slot].reserve_here,
                capture: `TX_CONTROLLER.g_tx[lane].slots.g_slot[slot].capture_here,
                retire: `TX_CONTROLLER.g_tx[lane].slots.g_slot[slot].retire_here,
                before_edge: '{
                    state: slot_state_t'(`TX_CONTROLLER.g_tx[lane].slots.state[slot]),
                    desc: 8'(`TX_CONTROLLER.g_tx[lane].slots.cell_ref[slot].desc),
                    address: 10'(`TX_CONTROLLER.g_tx[lane].slots.cell_ref[slot].address),
                    position: 5'(`TX_CONTROLLER.g_tx[lane].slots.cell_ref[slot].position),
                    data: `TX_CONTROLLER.g_tx[lane].slots.payload[slot]
                },
                after_edge: '0,
                reservation: '{
                    state: memory_tx_model_pkg::FREE,
                    desc: 8'(`TX_CONTROLLER.g_tx[lane].slots.issue_cell.desc),
                    address: 10'(`TX_CONTROLLER.g_tx[lane].slots.issue_cell.address),
                    position: 5'(`TX_CONTROLLER.g_tx[lane].slots.issue_cell.position),
                    data: '0
                },
                write_data: `TX_CONTROLLER.g_tx[lane].slots.capture_data
            };
        end
    end
