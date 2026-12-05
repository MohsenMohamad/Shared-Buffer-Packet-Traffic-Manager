`include "uvm_macros.svh"

package queue_bench_pkg;
    import tm_multi_fixed::*;
    import queue_types::*;
    import uvm_pkg::*;
    `include "queue_model.svh"
    `include "queue_coverage.svh"
`ifdef QUEUE_COMPACT_PREPARATION
    `include "queue_compact_ledger.svh"
`endif
    `include "queue_monitor.svh"
    `include "queue_scoreboard.svh"
    `include "queue_driver.svh"

    class queue_test extends uvm_test;
        `uvm_component_utils(queue_test)
        queue_driver driver;
        queue_monitor monitor;
        queue_scoreboard scoreboard;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            virtual queue_observation_if observation;
            virtual queue_caller_if caller;
            super.build_phase(phase);
            if (!uvm_config_db #(virtual queue_observation_if)::get(this, "", "observation", observation) ||
                !uvm_config_db #(virtual queue_caller_if)::get(this, "", "caller", caller))
                `uvm_fatal("QUEUE_CONFIG", "Missing queue boundary interfaces")
            scoreboard = new("scoreboard", this);
            monitor = new("monitor", this, observation);
            driver = new("driver", this, observation, caller, scoreboard);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            monitor.samples.connect(scoreboard.analysis_export);
        endfunction

        task run_phase(uvm_phase phase);
            int unsigned seed;
            string capture_path;
            string replay_path;
            bit has_seed;
            phase.raise_objection(this);
            has_seed = $value$plusargs("QUEUE_SEED=%d", seed);
            if (!$value$plusargs("QUEUE_CAPTURE=%s", capture_path)) capture_path = "";
            if (!$value$plusargs("QUEUE_REPLAY=%s", replay_path)) replay_path = "";
            scoreboard.configure_replay(capture_path, replay_path);
`ifdef QUEUE_MUTATION_ONLY
            driver.mutation_witness();
`else
`ifdef QUEUE_PRODUCTION
            if ($test$plusargs("QUEUE_TX_SLOT")) driver.tx_slot_witness();
            else if ($test$plusargs("QUEUE_RTL_MUTATION")) driver.mutation_witness();
            else
`endif
            if (has_seed && seed != 0) driver.random_campaign(seed);
            else if ($test$plusargs("QUEUE_DIRECTED") && !has_seed) driver.directed_campaign();
            else $fatal(1, "QUEUE_SELECTION select a directed case or positive seed");
`endif
            scoreboard.finish_replay();
`ifdef QUEUE_PRODUCTION
            $display("QUEUE_PRODUCTION_PASS");
`else
`ifdef QUEUE_COMPACT_PREPARATION
            $display("QUEUE_COMPACT_PREPARATION_PASS");
`else
            $display("QUEUE_PREPARATION_PASS");
`endif
`endif
            phase.drop_objection(this);
        endtask
    endclass
endpackage

module queue_bench;
    import queue_bench_pkg::*;
    import uvm_pkg::*;
    bit clk;
    always #5 clk = !clk;
    queue_observation_if observation(clk);
    queue_caller_if caller();
`ifdef QUEUE_PRODUCTION
    queue_production fixture(caller, observation);
`else
    queue_fixture fixture(caller, observation);
`endif

    initial begin
        uvm_config_db #(virtual queue_observation_if)::set(null, "uvm_test_top", "observation", observation);
        uvm_config_db #(virtual queue_caller_if)::set(null, "uvm_test_top", "caller", caller);
        run_test("queue_test");
    end
endmodule
