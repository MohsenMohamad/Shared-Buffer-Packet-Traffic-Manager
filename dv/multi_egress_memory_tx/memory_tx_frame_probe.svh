        for (genvar lane = 0; lane < MAX_PORTS; lane++) begin : g_frame_probe
            if (lane < N_TX) begin : g_lane
                // Compare both boundary observations. The scoreboard checks
                // the record against the independent ordered-frame model.
                assert property (@(posedge bus.clk)
                    bus.reset_n && $test$plusargs("TX_NATIVE_CLOSURE") |->
                    `TX_SYSTEM.binding[lane] === `TX_SYSTEM.controller.binding[lane] &&
                    `TX_SYSTEM.active_owner[lane] === `TX_SYSTEM.controller.active_owner[lane] &&
                    `TX_SYSTEM.next_owner[lane] === `TX_SYSTEM.controller.next_owner[lane] &&
                    `TX_SYSTEM.remaining[lane] === `TX_SYSTEM.controller.remaining[lane] &&
                    `TX_SYSTEM.egress[lane] === `TX_SYSTEM.controller.egress[lane]);
                assign bus.physical_frames[lane].connected = 1'b1;
                assign bus.physical_frames[lane].active_before =
                    `TX_SYSTEM.scheduler.scheduler.g_egress[lane].frames.active_index;
                assign bus.physical_frames[lane].active_after = '0;
                assign bus.physical_frames[lane].feedback =
                    `TX_SYSTEM.scheduler.scheduler.g_egress[lane].frames.accept;
                for (genvar slot = 0; slot < 2; slot++) begin : g_frame_slot
                    `define TX_FRAMES `TX_SYSTEM.scheduler.scheduler.g_egress[lane].frames
                    assign bus.physical_frames[lane].slots[slot] = '{
                        write_enable: `TX_FRAMES.slot_control[slot].write,
                        clear_enable: `TX_FRAMES.slot_control[slot].clear,
                        destination: `TX_FRAMES.slot_control[slot].destination,
                        before_edge: observed_binding(`TX_FRAMES.slots[slot]),
                        after_edge: '0,
                        write_data: observed_binding(`TX_FRAMES.slot_capture[slot]),
                        beats_before: 8'(`TX_FRAMES.beats[slot]),
                        beats_after: '0
                    };
                    `undef TX_FRAMES
                end
            end else assign bus.physical_frames[lane] = '0;
        end
