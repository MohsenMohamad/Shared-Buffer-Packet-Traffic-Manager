// Select the legal calls from the frozen queue campaign through its UVM factory.
`include "uvm_macros.svh"

package blind_queue_legal_pkg;
    import uvm_pkg::*;
    import queue_types::*;
    import queue_bench_pkg::*;

    class blind_queue_legal_test extends queue_test;
        `uvm_component_utils(blind_queue_legal_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        virtual task run_phase(uvm_phase phase);
            string capture;
            phase.raise_objection(this);
            if (!$value$plusargs("QUEUE_CAPTURE=%s", capture))
                `uvm_fatal("QUEUE_CONFIG", "Missing queue observation destination")
            scoreboard.configure_replay(capture, "");
            legal_campaign();
            scoreboard.finish_replay();
            $display("QUEUE_PRODUCTION_PASS");
            phase.drop_objection(this);
        endtask

        task legal_campaign();
            driver.exchange_witness(0);
            driver.exchange_witness(1);
            driver.pop_only_neighbor();
            driver.exchange_witness(3);
            driver.lane_witness((1 << N_TX)-1, 1, 1);
            driver.lane_witness((1 << N_TX)-1, 0, 0);
            driver.lane_witness(1 << (N_TX-1), 1, 0);
            driver.full_witness();
            driver.metadata_toggle_witness();
            driver.depth_toggle_witness();
            driver.epoch_witness();
            driver.cleanup_witness();
            driver.return_witness();
            for (int qid = 0; qid < N_Q; qid++) begin
                driver.append_packet(qid);
                driver.drain();
            end
            for (int mask = 0; mask < (1 << N_TX); mask++) begin
                driver.lane_witness(mask);
                for (int depth_class = 0; depth_class <= 2; depth_class++) begin
                    driver.lane_witness(mask, depth_class);
                    if (mask != 0 && depth_class != 0)
                        driver.lane_witness(mask, depth_class, 1);
                end
            end
            driver.identity_witness();
            if (!scoreboard.repeated_tag_binds || !scoreboard.checked_coverage.complete())
                `uvm_fatal("QUEUE_COVERAGE", "Incomplete directed coverage")

            // Keep each original legal neighbor, including the compact witnesses.
            driver.exchange_witness(0);
            driver.exchange_witness(1);
            driver.exchange_witness(3);
            driver.reset_epoch();
            driver.lane_witness((1 << N_TX)-1, 1, 1);
            driver.epoch_witness();
            driver.exchange_witness(1);
            driver.return_witness();
            driver.exchange_witness(0);

            driver.identity_witness();
            driver.reset_epoch();
            driver.lane_witness((1 << N_TX)-1, 2, 1);
            driver.reset_epoch();
            driver.lane_witness((1 << N_TX)-1);
            driver.reset_epoch();
            driver.lane_witness((1 << N_TX)-1);
            driver.reset_epoch();
            driver.lane_witness((1 << N_TX)-1);
            driver.exchange_witness(0);
            driver.exchange_witness(0);
            driver.exchange_witness(0);
            driver.reset_epoch();
            driver.step('0, LEGAL, LEGAL, 0);
            driver.cell_return_witness();
            driver.retirement_reuse_witness();
            driver.lookahead_witness(128);
            driver.lookahead_witness(136, 1);
            driver.reset_epoch();
            driver.drain();
        endtask
    endclass
endpackage

module blind_queue_bench;
    queue_bench registered_environment();
    initial void'(blind_queue_legal_pkg::blind_queue_legal_test::get_type());
endmodule
