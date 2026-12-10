localparam int LANES = 4;
localparam int CLASSES = 4;
localparam int QUEUES = LANES * CLASSES;
localparam int DESCRIPTORS = 256;
localparam int UNIT = 65536;

typedef enum bit [1:0] {DRR, RR, STRICT_DRR} mode_t;
typedef enum bit [2:0] {HOLD, LOCAL_RESET, INIT, CONFIGURE, START, STOP} control_t;
typedef enum bit [2:0] {NO_VISIT, NEW_MISS, NEW_BIND, KEEP_BIND,
                        KEEP_MISS, RESUME_BIND, RESUME_MISS} visit_t;

typedef struct packed {
  bit [1:0] ingress;
  bit [15:0] tag;
  bit [9:0] first_cell;
  bit [10:0] cells;
  bit [15:0] bytes;
  bit [1:0] ecn;
  bit mark;
} metadata_t;

typedef struct packed {
  bit present;
  bit [3:0] qid;
  bit [7:0] descriptor;
  metadata_t metadata;
} record_t;

typedef struct packed {
  bit present;
  bit [3:0] qid;
  bit [7:0] descriptor;
} dispatch_t;

typedef struct packed {
  bit enabled;
  bit [19:0] rate;
  bit [15:0] capacity;
} bucket_t;

typedef struct packed {
  mode_t [LANES-1:0] mode;
  bit [LANES-1:0][1:0] high_class;
  bit [QUEUES-1:0][12:0] quantum;
  bucket_t [QUEUES-1:0] queue_bucket;
  bucket_t [LANES-1:0] port_bucket;
} config_t;

typedef struct packed {
  control_t control;
  config_t policy;
  record_t publication;
  bit [LANES-1:0] ready;
  // Payload availability is an abstract TX caller input. An offer holds until accepted.
  bit [LANES-1:0] offer;
} request_t;

typedef struct packed {
  record_t record;
  bit [7:0] remaining;
} slot_t;

typedef struct packed {
  bit initialized;
  bit run;
  record_t [QUEUES-1:0] head;
  bit [QUEUES-1:0][8:0] depth;
  bit [QUEUES-1:0] active;
  bit [QUEUES-1:0][12:0] deficit;
  bit [QUEUES-1:0] visit_open;
  bit [LANES-1:0][1:0] cursor;
  bit [LANES-1:0] retained;
  bit [QUEUES-1:0][31:0] queue_balance;
  bit [LANES-1:0][31:0] port_balance;
  slot_t [LANES-1:0] current;
  record_t [LANES-1:0] successor;
} state_t;

typedef struct packed {
  bit present;
  bit final_beat;
  bit [7:0] descriptor;
} transfer_t;

typedef struct packed {
  record_t appended;
  dispatch_t [LANES-1:0] popped;
  record_t [LANES-1:0] binding;
  record_t [LANES-1:0] slot_write;
  transfer_t [LANES-1:0] accepted;
  record_t [LANES-1:0] promoted;
  state_t settled;
} sampled_t;

typedef struct packed {
  bit [LANES-1:0][3:0] eligible;
  visit_t [LANES-1:0] visit;
  bit [LANES-1:0][3:0] visited_qid;
  bit [LANES-1:0] parked;
  bit [LANES-1:0] opportunity;
  bit [LANES-1:0][12:0] visit_credit;
  bit [LANES-1:0] credit_overflow;
} decisions_t;

function automatic int egress_count(int profile);
  return profile == 0 ? 4 : 2;
endfunction

function automatic int frame_max(int profile);
  return profile == 0 ? 1536 : 192;
endfunction

function automatic int descriptor_count(int profile);
  return profile == 0 ? 256 : 8;
endfunction

function automatic int cell_count(int profile);
  return profile == 0 ? 1024 : 16;
endfunction

function automatic int frame_beats(record_t frame);
  return (int'(frame.metadata.bytes) + 7) / 8;
endfunction

function automatic config_t default_policy(int profile);
  config_t result = '0;
  for (int port_id = 0; port_id < egress_count(profile); port_id++) begin
    result.port_bucket[port_id] = '{0, 20'h80000, 16'(frame_max(profile))};
    for (int offset = 0; offset < CLASSES; offset++) begin
      int qid = CLASSES * port_id + offset;
      result.quantum[qid] = 13'(frame_max(profile));
      result.queue_bucket[qid] = result.port_bucket[port_id];
    end
  end
  return result;
endfunction

typedef enum bit [4:0] {
  CLEAN, WRONG_RR, BEAT_CREDIT, EXTRA_QUANTUM, CLEAR_REPLACEMENT,
  POST_REFILL, OMIT_DEBIT, LATE_DEBIT, DOUBLE_DEBIT, LOSE_CARRY,
  EARLY_BIND, TENTATIVE_DEBIT, REPLACE_SUCCESSOR, CROSS_LANE,
  OMIT_LAST_BIND, STALE_RESET, CLEAR_IDLE_CURSOR, DUPLICATE_SLOT_WRITE,
  WRONG_QUEUE_DEBIT, WRONG_PORT_DEBIT, STALE_STRICT, RESET_RUN_CURSOR, WRONG_SLOT_RTL,
  REPEATED_PARK, LOST_CURRENT, SPURIOUS_CURRENT
} fault_t;

typedef record_t [LANES-1:0][1:0] slot_writes_t;

typedef struct packed {
  bit present;
  bit [3:0] qid;
} selection_t;

typedef struct packed {
  bit clear;
  bit write;
  bit destination;
} slot_op_t;

typedef struct packed {
  int unsigned serial;
  request_t request;
  sampled_t observed;
  slot_writes_t physical_writes;
  bit [LANES-1:0] active_bank_before;
  bit [LANES-1:0] active_bank_after;
  record_t [QUEUES-1:0] old_heads;
  selection_t [LANES-1:0] selected;
  bit [LANES-1:0] window;
  bit [LANES-1:0] current_before;
  bit [LANES-1:0] new_park;
  slot_op_t [LANES-1:0][1:0] slot_ops;
  slot_writes_t banks_before;
  slot_writes_t banks_after;
  bit async_quiet;
  fault_t fault;
  bit triggered;
} trace_t;
