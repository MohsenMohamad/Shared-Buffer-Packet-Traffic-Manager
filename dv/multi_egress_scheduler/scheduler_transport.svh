class scheduler_command extends uvm_sequence_item;
  request_t pins;
  fault_t fault;
  function new(string name = "scheduler_command");
    super.new(name);
  endfunction
endclass

class scheduler_edge extends uvm_sequence_item;
  trace_t sample;
  function new(string name = "scheduler_edge");
    super.new(name);
  endfunction
endclass

class scheduler_driver extends uvm_driver #(scheduler_command);
  virtual scheduler_bus bus;
  int unsigned serial;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    scheduler_command item;
    forever begin
      seq_item_port.get_next_item(item);
      @(negedge bus.clk);
      bus.valid = 1;
      bus.request = item.pins;
      bus.fault = item.fault;
      bus.serial = serial++;
      @(posedge bus.clk);
      #2;
      seq_item_port.item_done();
    end
  endtask
endclass

class scheduler_monitor extends uvm_monitor;
  virtual scheduler_bus bus;
  uvm_analysis_port #(scheduler_edge) sampled;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sampled = new("sampled", this);
  endfunction

  function automatic sampled_t normalize(sampled_t pins);
    if (!pins.appended.present) pins.appended = '0;
    for (int lane = 0; lane < LANES; lane++) begin
      if (!pins.popped[lane].present) pins.popped[lane] = '0;
      if (!pins.binding[lane].present) pins.binding[lane] = '0;
      if (!pins.slot_write[lane].present) pins.slot_write[lane] = '0;
      if (!pins.accepted[lane].present) pins.accepted[lane] = '0;
      if (!pins.promoted[lane].present) pins.promoted[lane] = '0;
      if (!pins.settled.current[lane].record.present) pins.settled.current[lane] = '0;
      if (!pins.settled.successor[lane].present) pins.settled.successor[lane] = '0;
    end
    for (int qid = 0; qid < QUEUES; qid++)
      if (!pins.settled.head[qid].present) pins.settled.head[qid] = '0;
    return pins;
  endfunction

  function automatic slot_writes_t normalize_writes(slot_writes_t writes);
    for (int lane = 0; lane < LANES; lane++)
      for (int bank = 0; bank < 2; bank++)
        if (!writes[lane][bank].present) writes[lane][bank] = '0;
    return writes;
  endfunction

  virtual task run_phase(uvm_phase phase);
    scheduler_edge item;
    bit quiet;
    forever begin
      @(negedge bus.clk);
      #2;
      quiet = 0;
      if (bus.valid && bus.request.control == LOCAL_RESET)
        quiet = normalize(bus.actions) == '0 && normalize_writes(bus.physical_writes) == '0;
`ifdef SCHEDULER_PRODUCTION
      if (bus.valid && bus.request.control == LOCAL_RESET) begin
        quiet &= bus.selected == '0 && bus.settled.head == '0 && bus.window == '0;
        foreach (bus.slot_ops[lane, bank])
          quiet &= !bus.slot_ops[lane][bank].write && !bus.slot_ops[lane][bank].clear;
      end
`endif
      @(posedge bus.clk);
      if (bus.valid) begin
        item = new();
        item.sample.serial = bus.serial;
        item.sample.request = bus.request;
        item.sample.observed = bus.actions;
        item.sample.physical_writes = normalize_writes(bus.physical_writes);
        item.sample.active_bank_before = bus.active_bank;
`ifdef SCHEDULER_PRODUCTION
        item.sample.old_heads = bus.settled.head;
        item.sample.selected = bus.selected;
        item.sample.window = bus.window;
        item.sample.slot_ops = bus.slot_ops;
        item.sample.banks_before = bus.banks;
`endif
        for (int lane = 0; lane < LANES; lane++) begin
          // Preserve raw writes even when the architectural capture has one record.
          item.sample.observed.slot_write[lane] = item.sample.physical_writes[lane][0].present ?
                                                item.sample.physical_writes[lane][0] :
                                                item.sample.physical_writes[lane][1];
        end
        item.sample.fault = bus.fault;
        item.sample.triggered = bus.triggered;
        item.sample.async_quiet = quiet;
        #1;
        item.sample.observed.settled = bus.settled;
        item.sample.active_bank_after = bus.active_bank;
`ifdef SCHEDULER_PRODUCTION
        item.sample.banks_after = bus.banks;
        for (int lane = 0; lane < LANES; lane++)
          if (item.sample.observed.accepted[lane].final_beat)
            item.sample.observed.promoted[lane] = bus.banks[lane][bus.active_bank[lane]];
`endif
        item.sample.observed = normalize(item.sample.observed);
        sampled.write(item);
      end
    end
  endtask
endclass
