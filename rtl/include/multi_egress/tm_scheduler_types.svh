// Include in the parameter list after the common queue records.
localparam int MAX_BEATS = (MAX_FRAME_BYTES + DATA_W/8 - 1) / (DATA_W/8),
localparam int BEAT_COUNT_W = MAX_BEATS > 0 ? $clog2(MAX_BEATS+1) : 1,
localparam type beat_count_t = logic [BEAT_COUNT_W-1:0]
