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
endinterface
