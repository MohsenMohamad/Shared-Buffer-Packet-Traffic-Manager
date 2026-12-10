module scheduler_visit_formal (
    input logic clk, rst_n, running,
    input logic [1:0] window,
    input tm_multi_fixed::schedule_mode_t [1:0] mode,
    input logic [1:0][1:0] strict_class,
    input logic [1:0][3:0] present, eligible, last_after_merge,
    input tm_scheduler_pkg::quantum_t [1:0][3:0] quantum,
    input tm_scheduler_pkg::frame_length_t [1:0][3:0] length
);
    import tm_multi_fixed::*;
    typedef logic [1:0] class_t;
    typedef logic [12:0] deficit_t;

    logic sampled = 1'b0;
    always @(posedge clk) begin
        sampled <= 1'b1;
        if (!sampled) assume (!rst_n);
    end

    for (genvar lane = 0; lane < 2; lane++) begin : g_lane
        tm_queue_pkg::selection_t selection;
        logic [3:0] fit, visit_open, popped;
        deficit_t [3:0] deficit;
        class_t cursor, examined;
        logic attempt, drained;
        assign drained = selection.present && last_after_merge[lane][selection.traffic_class];

        tm_class_select selector (.window(window[lane]), .mode(mode[lane]),
            .strict_class(strict_class[lane]), .cursor, .eligible(eligible[lane]),
            .fits_deficit(fit), .select_head(selection), .drr_attempt(attempt), .examined);
        tm_drr_state visits (.clk, .rst_n, .window(window[lane]), .mode(mode[lane]),
            .strict_class(strict_class[lane]), .eligible(eligible[lane]),
            .quantum(quantum[lane]), .head_length(length[lane]), .attempt, .examined,
            .dispatch(selection.present), .drained, .dispatched_class(selection.traffic_class),
            .fits_deficit(fit), .cursor, .visit_open, .deficit);

        class_t start_class = '0;
        logic current = 1'b0;
        logic [3:0] open_visits = '0;
        deficit_t [3:0] saved = '0;

        logic park, strict_wins, opportunity, expected_attempt, bind_frame, empty;
        class_t first, chosen, following;
        logic keep_current;
        logic [13:0] trial;

        always_comb begin
            opportunity = rst_n && window[lane];
            strict_wins = mode[lane] == STRICT_DRR && eligible[lane][strict_class[lane]];
            park = opportunity && mode[lane] != PACKET_RR && !strict_wins &&
                   current && !eligible[lane][start_class];
            first = park ? start_class + class_t'(1) : start_class;
            chosen = first;
            expected_attempt = 1'b0;
            for (int offset = 3; offset >= 0; offset--) begin
                automatic class_t cls = first + class_t'(offset);
                if (eligible[lane][cls] && (mode[lane] != STRICT_DRR || cls != strict_class[lane])) begin
                    chosen = cls;
                    expected_attempt = 1'b1;
                end
            end
            if (strict_wins) chosen = strict_class[lane];
            trial = 14'(saved[chosen]) + (open_visits[chosen] ? 14'd0 : 14'(quantum[lane][chosen]));
            bind_frame = opportunity && (strict_wins || (expected_attempt &&
                         (mode[lane] == PACKET_RR || trial >= 14'(length[lane][chosen]))));
            empty = bind_frame && last_after_merge[lane][chosen];
            expected_attempt &= opportunity && !strict_wins && mode[lane] != PACKET_RR;

            following = first;
            keep_current = current && !park;
            if (expected_attempt) begin
                keep_current = bind_frame && !empty;
                following = keep_current ? chosen : chosen + class_t'(1);
            end else if (bind_frame && mode[lane] == PACKET_RR) begin
                keep_current = 1'b0;
                following = chosen + class_t'(1);
            end
        end

        always @(posedge clk) begin
            if (!rst_n || !running) begin
                assume (!window[lane]);
                assume (!(|present[lane]));
            end
            if (!rst_n) begin
                start_class <= '0;
                current <= 1'b0;
                a_reset_visit: assert (!visits.current_valid && !visits.new_park &&
                                      cursor == 0 && visit_open == 0 && deficit == 0);
            end else begin
                assume (mode[lane] inside {PACKET_RR, PURE_DRR, STRICT_DRR});
                if (sampled && $past(rst_n) && running && $past(running)) begin
                    assume ($stable(mode[lane]));
                    assume ($stable(strict_class[lane]));
                    assume ($stable(quantum[lane]));
                end
                assert (cursor == start_class && visits.current_valid == current);
                assert (visits.new_park == park);
                assert (!current || open_visits[start_class]);
                if (mode[lane] == STRICT_DRR) begin
                    assert (!open_visits[strict_class[lane]]);
                    assert (saved[strict_class[lane]] == 0);
                end
                if (mode[lane] == PACKET_RR) begin
                    assert (!current && open_visits == 0 && saved == 0);
                end
                assert (selection.present == bind_frame);
                if (bind_frame) assert (selection.traffic_class == chosen);
                assert (attempt == expected_attempt);
                if (attempt) begin
                    assert (examined == chosen);
                    assert (trial <= 14'd4287);
                end
                start_class <= following;
                current <= keep_current;
            end
        end

        for (genvar cls = 0; cls < 4; cls++) begin : g_class
            assign popped[cls] = selection.present && selection.traffic_class == class_t'(cls);
            wire visit = expected_attempt && chosen == class_t'(cls);
            always @(posedge clk) begin
                if (!rst_n) begin
                    open_visits[cls] <= 1'b0;
                    saved[cls] <= '0;
                end else begin
                    assume (quantum[lane][cls] inside {[13'd64:13'd4096]});
                    assume (!eligible[lane][cls] || present[lane][cls]);
                    if (present[lane][cls]) assume (length[lane][cls] inside {[16'd60:16'd192]});
                    if (sampled && $past(rst_n) && $past(present[lane][cls]) && !$past(popped[cls])) begin
                        assume (present[lane][cls]);
                        assume ($stable(length[lane][cls]));
                    end
                    if (sampled && $past(rst_n) && $past(popped[cls]))
                        assume (present[lane][cls] == !$past(last_after_merge[lane][cls]));

                    assert (deficit[cls] == saved[cls] && visit_open[cls] == open_visits[cls]);
                    assert (visits.quantum_events[cls] == (visit && !open_visits[cls]));
                    assert (visits.debit_events[cls] == (visit && bind_frame));
                    if (open_visits[cls]) begin
                        assert (present[lane][cls]);
                        assert (saved[cls] < quantum[lane][cls]);
                    end else if (saved[cls] != 0) begin
                        assert (present[lane][cls]);
                        assert (16'(saved[cls]) < length[lane][cls]);
                    end

                    if (empty && chosen == class_t'(cls)) begin
                        saved[cls] <= '0;
                        open_visits[cls] <= 1'b0;
                    end else if (visit) begin
                        saved[cls] <= deficit_t'(trial - (bind_frame ? 14'(length[lane][cls]) : 14'd0));
                        open_visits[cls] <= bind_frame;
                    end
                end
            end
        end
    end
endmodule
