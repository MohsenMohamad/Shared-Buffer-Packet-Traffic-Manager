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
  state_t settled;
endinterface
