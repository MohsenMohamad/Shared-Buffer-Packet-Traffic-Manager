class scheduler_sequence extends uvm_sequence #(scheduler_command);
  scheduler_scoreboard checks;
  int profile;
  int lanes;
  int max_bytes;
  bit [LANES-1:0] all_ports;
  bit [DESCRIPTORS-1:0] descriptors;
  bit [1023:0] cells;
  int first_cell[DESCRIPTORS];
  int cell_span[DESCRIPTORS];
  int unsigned generator;
  config_t configured;

  function new(string name = "scheduler_sequence");
    super.new(name);
  endfunction

  function void setup(scheduler_scoreboard scoreboard);
    checks = scoreboard;
    profile = checks.profile;
    lanes = checks.lanes;
    max_bytes = frame_max(profile);
    all_ports = LANES'((1 << lanes) - 1);
  endfunction

  function automatic void require(bit condition, string witness);
    if (!condition)
      `uvm_fatal("DIRECTED_WITNESS", $sformatf("edge=%0d %s", checks.latest.serial, witness))
  endfunction

  function automatic state_t state();
    return checks.latest.observed.settled;
  endfunction

  function automatic record_t binding(int lane = 0);
    return checks.latest.observed.binding[lane];
  endfunction

  function automatic bucket_t bucket(int rate = UNIT, int capacity = -1);
    return '{1, 20'(rate), 16'(capacity < 0 ? max_bytes : capacity)};
  endfunction

  function automatic config_t policy_for(mode_t mode);
    config_t policy = default_policy(profile);
    for (int lane = 0; lane < lanes; lane++) policy.mode[lane] = mode;
    return policy;
  endfunction

  function automatic record_t publication(int qid, int bytes, bit high_id = 0);
    record_t frame = '0;
    int length_in_cells = (bytes + 63) / 64;
    int chosen_descriptor = -1;
    int chosen_cell = -1;
    bit range_free;
    for (int index = 0; index < descriptor_count(profile); index++) begin
      int descriptor = high_id ? descriptor_count(profile) - 1 - index : index;
      if (!descriptors[descriptor]) begin
        chosen_descriptor = descriptor;
        break;
      end
    end
    if (chosen_descriptor < 0) return '0;
    for (int index = 0; index <= cell_count(profile) - length_in_cells; index++) begin
      int address = high_id ? cell_count(profile) - length_in_cells - index : index;
      range_free = 1;
      for (int k = 0; k < length_in_cells; k++) range_free &= !cells[address + k];
      if (range_free) begin
        chosen_cell = address;
        break;
      end
    end
    if (chosen_cell < 0) return '0;
    frame.present = 1;
    frame.qid = 4'(qid);
    frame.descriptor = 8'(chosen_descriptor);
    frame.metadata = '{2'(chosen_descriptor % lanes), 16'hdab0, 10'(chosen_cell),
                       11'(length_in_cells), 16'(bytes),
                       (high_id ? 2'b10 : 2'b01), high_id};
    return frame;
  endfunction

  task automatic send(request_t pins, fault_t fault = CLEAN);
    scheduler_command item = new();
    transfer_t retired;
    int owner;
    if (pins.control == LOCAL_RESET) begin
      descriptors = '0;
      cells = '0;
    end
    if (pins.publication.present) begin
      owner = int'(pins.publication.descriptor);
      descriptors[owner] = 1;
      first_cell[owner] = int'(pins.publication.metadata.first_cell);
      cell_span[owner] = int'(pins.publication.metadata.cells);
      for (int k = 0; k < cell_span[owner]; k++) cells[first_cell[owner] + k] = 1;
    end
    start_item(item);
    item.pins = pins;
    item.fault = fault;
    finish_item(item);
    for (int lane = 0; lane < lanes; lane++) begin
      retired = checks.latest.observed.accepted[lane];
      if (retired.present && retired.final_beat) begin
        owner = int'(retired.descriptor);
        require(descriptors[owner], "TX caller retired an unowned descriptor");
        for (int k = 0; k < cell_span[owner]; k++) cells[first_cell[owner] + k] = 0;
        descriptors[owner] = 0;
      end
    end
  endtask

  task automatic cycle(bit [LANES-1:0] ready = 0, record_t frame = '0, fault_t fault = CLEAN);
    request_t pins = '0;
    state_t before_edge = state();
    pins.ready = ready;
    for (int lane = 0; lane < lanes; lane++)
      pins.offer[lane] = before_edge.current[lane].record.present;
    pins.publication = frame;
    send(pins, fault);
  endtask

  task automatic publish(int qid, int bytes, bit [LANES-1:0] ready = 0,
                         bit high_id = 0, fault_t fault = CLEAN);
    record_t frame = publication(qid, bytes, high_id);
    require(frame.present, $sformatf("directed publication capacity q=%0d bytes=%0d", qid, bytes));
    cycle(ready, frame, fault);
  endtask

  task automatic control(control_t operation, config_t config_image = '0, fault_t fault = CLEAN);
    request_t pins = '0;
    pins.control = operation;
    pins.policy = config_image;
    if (operation == CONFIGURE) configured = config_image;
    send(pins, fault);
  endtask

  task automatic boot(config_t policy, fault_t fault = CLEAN);
    control(LOCAL_RESET, '0, fault);
    control(LOCAL_RESET);
    control(INIT);
    cycle();
    control(CONFIGURE, policy);
    control(START);
  endtask

  task automatic drain();
    for (int tick = 0; tick < 100000; tick++) begin
      if (checks.shutdown_alarm() == "") begin
        require(descriptors == 0 && cells == 0, "caller ownership at end of drain");
        return;
      end
      cycle(all_ports);
    end
    `uvm_fatal("DRAIN", "Ownership remained after the bounded drain")
  endtask

  function automatic int unsigned next_random();
    generator ^= generator << 13;
    generator ^= generator >> 17;
    generator ^= generator << 5;
    return generator;
  endfunction

  virtual task body();
    boot(policy_for(RR));
    publish(0, 65, 0, 1);
    require(!binding().present, "empty publication was immediately eligible");
    cycle();
    require(binding().present && binding().metadata.bytes == 65, "old head must bind");
    drain();
    control(STOP);
  endtask
endclass
