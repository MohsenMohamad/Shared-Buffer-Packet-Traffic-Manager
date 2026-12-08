package scheduler_types;
  `include "scheduler_types.svh"
endpackage

interface scheduler_bus(input logic clk);
  import scheduler_types::*;
  bit valid;
  int unsigned serial;
  request_t request;
  fault_t fault;
  bit triggered;
  sampled_t actions;
  slot_writes_t physical_writes;
  bit [LANES-1:0] active_bank;
  state_t settled;
  selection_t [LANES-1:0] selected;
  bit [LANES-1:0] window;
  bit [LANES-1:0] new_park;
  slot_op_t [LANES-1:0][1:0] slot_ops;
  slot_writes_t banks;
endinterface
