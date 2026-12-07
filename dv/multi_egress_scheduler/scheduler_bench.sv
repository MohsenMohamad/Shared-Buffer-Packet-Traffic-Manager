package scheduler_bench_pkg;
  import scheduler_types::*;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "scheduler_model.svh"
  `include "scheduler_transport.svh"
  `include "scheduler_coverage.svh"
  `include "scheduler_scoreboard.svh"
  `include "scheduler_sequence.svh"
  `include "scheduler_directed.svh"
  `include "scheduler_random.svh"
`ifdef SCHEDULER_PRODUCTION
  `include "scheduler_stress.svh"
`endif

  class scheduler_test extends uvm_test;
    `uvm_component_utils(scheduler_test)
    uvm_sequencer #(scheduler_command) sequencer;
    scheduler_driver driver;
    scheduler_monitor monitor;
    scheduler_scoreboard scoreboard;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      virtual scheduler_bus bus;
      int profile;
      if (!uvm_config_db#(virtual scheduler_bus)::get(this, "", "bus", bus) ||
          !uvm_config_db#(int)::get(this, "", "profile", profile))
        `uvm_fatal("CONFIG", "Scheduler bus or profile is absent")
      sequencer = new("sequencer", this);
      driver = new("driver", this);
      monitor = new("monitor", this);
      scoreboard = new("scoreboard", this);
      driver.bus = bus;
      monitor.bus = bus;
      scoreboard.select_profile(profile);
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.sampled.connect(scoreboard.analysis_export);
    endfunction

    virtual task run_phase(uvm_phase phase);
      scheduler_sequence smoke;
      scheduler_directed directed;
      scheduler_random random_campaign;
      int unsigned seed;
      bit run_directed = $test$plusargs("SCHED_DIRECTED");
      string capture;
      string replay = "";
`ifdef SCHEDULER_PRODUCTION
      string mutation;
`endif
      phase.raise_objection(this);
      if (!$value$plusargs("SCHED_CAPTURE=%s", capture))
        `uvm_fatal("CONFIG", "No trace destination")
      void'($value$plusargs("SCHED_REPLAY=%s", replay));
      scoreboard.trace_open(capture, replay);
`ifdef SCHEDULER_PRODUCTION
      if ($test$plusargs("SCHED_STRESS")) begin
        scheduler_stress stress = new();
        stress.setup(scoreboard);
        stress.start(sequencer);
      end else if ($value$plusargs("SCHED_RTL_WITNESS=%s", mutation)) begin
        scheduler_mutation_witness witness = new();
        witness.setup(scoreboard);
        witness.mutation = mutation;
        witness.start(sequencer);
      end else if ($test$plusargs("SCHED_PARKED_CURSOR")) begin
        scheduler_parked_cursor_witness witness = new();
        witness.setup(scoreboard);
        witness.start(sequencer);
      end else if ($test$plusargs("SCHED_ADAPTER_WITNESS")) begin
        scheduler_adapter_witness witness = new();
        witness.setup(scoreboard);
        witness.start(sequencer);
      end else
`endif
      if (run_directed) begin
        directed = new();
        directed.setup(scoreboard);
        directed.start(sequencer);
      end else if ($value$plusargs("SCHED_SEED=%d", seed) && seed != 0) begin
        random_campaign = new();
        random_campaign.setup(scoreboard);
        random_campaign.seed = seed;
        random_campaign.start(sequencer);
      end else if ($test$plusargs("SCHED_SMOKE")) begin
        smoke = new();
        smoke.setup(scoreboard);
        smoke.start(sequencer);
      end else `uvm_fatal("CONFIG", "No nonempty scheduler test selected")
      scoreboard.finish(run_directed);
`ifdef SCHEDULER_PRODUCTION
      $display("SCHEDULER_PRODUCTION_PASS");
`else
      $display("SCHEDULER_PREPARATION_PASS");
`endif
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module scheduler_bench;
  import uvm_pkg::*;
  import scheduler_bench_pkg::*;
`ifdef SCHEDULER_SMALL
  localparam int PROFILE = 1;
`else
  localparam int PROFILE = 0;
`endif
  bit clk;
  always #5 clk = !clk;
  scheduler_bus bus(clk);
`ifdef SCHEDULER_PRODUCTION
  scheduler_production #(.PROFILE(PROFILE)) device(bus);
`else
  scheduler_fixture #(.PROFILE(PROFILE)) device(bus);
`endif

  initial begin
    uvm_config_db#(virtual scheduler_bus)::set(null, "*", "bus", bus);
    uvm_config_db#(int)::set(null, "*", "profile", PROFILE);
    run_test("scheduler_test");
  end
endmodule
