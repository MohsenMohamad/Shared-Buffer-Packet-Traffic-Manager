// Drive legal concrete input sequences for expensive cover families. The
// unconstrained proof and cover tasks do not elaborate these premises.
int unsigned edge_number = 0;
wire park_case = COVER_WITNESS == 1;
wire reset_again = !park_case && edge_number inside {18, 19};
wire [N_CELL-1:0] first_span = park_case ? N_CELL'(7) : N_CELL'(1);
wire frame0 = edge_number == 4;
wire frame1 = edge_number == (park_case ? 5 : 12);
wire frame2 = edge_number == (park_case ? 6 : 14);
wire frame3 = !park_case && edge_number == 22;

always @(posedge clk) begin
  edge_number <= edge_number + 1;
  assume (rst_n == (edge_number >= 2 && !reset_again));
  assume (run_enable == (edge_number >= 3 &&
                         (park_case || edge_number < 18 || edge_number >= 21)));
  assume (sink == N_TX'(edge_number >= (park_case ? 7 : 6)));
  for (int qid = 0; qid < N_Q; qid++) begin
    assume (queue_config[qid].quantum == (park_case && qid == 0 ? 13'd4096 : 13'd192));
    assume (queue_config[qid].bucket.enabled == (park_case && qid == 0));
    assume (queue_config[qid].bucket.capacity == 16'd192);
    assume (queue_config[qid].bucket.rate == 20'h80000);
  end
  for (int lane = 0; lane < N_TX; lane++) begin
    assume (port_config[lane].mode == PURE_DRR && port_config[lane].strict_class == 0);
    assume (port_config[lane].bucket.enabled == (!park_case && lane == 0));
    assume (port_config[lane].bucket.capacity == 16'd384);
    assume (port_config[lane].bucket.rate == 20'h10000);
  end

  assume (publication.present == (frame0 || frame1 || frame2 || frame3));
  if (publication.present) begin
    assume (publication.metadata.source == 0 && publication.metadata.tag_value == 0 &&
            publication.metadata.original_ecn == 0 && !publication.metadata.mark_request);
    if (frame0 || frame3) begin
      assume (publication.qid == 0 && publication.desc == 0 &&
              publication.metadata.first_cell == 0 && assigned_cells == first_span);
      assume (publication.metadata.length == (park_case ? 16'd136 : 16'd64));
    end else if (frame1) begin
      assume (publication.qid == (park_case ? qid_t'(0) : qid_t'(1)) &&
              publication.desc == 1 && publication.metadata.first_cell == 3 &&
              assigned_cells == N_CELL'(56));
      assume (publication.metadata.length == (park_case ? 16'd192 : 16'd129));
    end else begin
      assume (publication.qid == (park_case ? qid_t'(1) : qid_t'(2)) &&
              publication.desc == 2 && publication.metadata.first_cell == 6 &&
              assigned_cells == N_CELL'(64) && publication.metadata.length == 16'd60);
    end
  end
end
