class ingress_dynamic_plan extends ingress_ecn_plan;
    randc bit [5:0] boundary;
    rand int unsigned remainder_origin, backing_offset;
    int cells;

    constraint legal_boundary {
        boundary < 48;
        remainder_origin inside {[1:cells-1]};
        backing_offset inside {[1:ports*CLASS_COUNT-1]};
    }

    function new(string name = "ingress_dynamic_plan");
        super.new(name);
    endfunction
endclass

class ingress_dynamic_sequence extends ingress_targeted_workload;
    typedef struct packed {
        int alpha, minimum, backing, held, demand, post, relation;
    } boundary_t;

    int triggered, rounding, protected_shapes;

    function new(string name = "ingress_dynamic_sequence");
        super.new(name);
    endfunction

    // At the selected post-decision shared remainder S, use the closest
    // positive excess E on the requested side of floor(alpha * S / 256).
    // If the last frame cannot provide all E, first earn E - demand under
    // the same policy. An idle protected queue supplies the backing minimum.
    function automatic bit locate_rounding(ingress_dynamic_plan plan, output boundary_t point);
        int alphas[8] = '{0, 1, 64, 255, 256, 257, 4096, 513};
        int relation, fractional, alpha;
        relation = int'(plan.boundary) % 3;
        fractional = (int'(plan.boundary) / 3) % 2;
        alpha = alphas[int'(plan.boundary) / 6];
        if (alpha == 513 && fractional == 0)
            alpha = 512;
        for (int step = 0; step < capacity - 1; step++) begin
            int shared_space, product, excess, demand, old_held;
            shared_space = 1 + (int'(plan.remainder_origin) - 1 + step) % (capacity - 1);
            product = alpha * shared_space;
            excess = product / 256 + relation - 1;
            if (int'(product % 256 != 0) != fractional || excess < 1 ||
                excess + shared_space > capacity)
                continue;
            demand = excess < max_frame / 64 ? excess : max_frame / 64;
            old_held = excess - demand;
            // The odd alpha codepoints need S divisible by 256 for an
            // integral product. Their first such exact boundary genuinely
            // needs a larger held population than the usual short setup.
            if (old_held > 2*max_frame/64 && !(fractional == 0 && shared_space == 256 &&
                                             (alpha inside {255, 257})))
                continue;
            if (old_held > alpha * (shared_space + demand) / 256)
                continue;
            point = '{alpha, 0, capacity - shared_space - excess, old_held, demand,
                      shared_space, relation};
            return 1;
        end
        return 0;
    endfunction

    task populate(int qid, int held, ingress_dynamic_plan plan, ref int frame);
        int added = 0;
        while (added < held) begin
            int cells, length, lane;
            cells = held - added;
            if (cells > max_frame / 64)
                cells = max_frame / 64;
            length = 64*cells;
            lane = (int'(plan.abort_source) + frame) % ports;
            send_tail(lane, 0, length, plan, frame, 0, qid);
            wait_old_owner(qid, plan.tag_seed ^ 16'(frame), 0);
            added += cells;
            if (int'(observed.settled.pool.held[qid]) != added)
                $fatal(1, "Dynamic target prehistory did not grant %0d held credits", added);
            frame++;
        end
    endtask

    task run_boundary(ingress_dynamic_plan plan, boundary_t point, int prefix_mode = 0,
                      int elsewhere = 0);
        int qid, backing_qid, peer_qid, source_lane, peer_lane, target_rank, frame;
        int old_excess, next_excess, protected_free, measured_post, bound, relation;
        int target_old, length, reserve_delta;
        edge_t actual;
        qid = CLASS_COUNT * int'(plan.egress) + int'(plan.traffic_class);
        backing_qid = (qid + int'(plan.backing_offset)) % (ports * CLASS_COUNT);
        peer_qid = prefix_mode == 1 ? qid : (qid + 1) % (ports * CLASS_COUNT);
        current_policy = defaults();
        current_policy.dynamic_policy = 1;
        current_policy.minimum[qid] = 11'(point.minimum);
        current_policy.minimum[backing_qid] = 11'(point.backing);
        current_policy.alpha[qid] = 13'(point.alpha);
        current_policy.alpha[peer_qid] = prefix_mode == 2 ? 13'd4096 : current_policy.alpha[peer_qid];
        if (elsewhere != 0)
            for (int q = 0; q < ports*CLASS_COUNT; q++)
                if (q != qid)
                    current_policy.alpha[q] = 13'd4096;
        offers = '0;
        sample_edge();
        frame = 1;
        populate(qid, point.held, plan, frame);
        // At the tightest old U, each borrowing queue may retain at
        // most 16 times U under alpha 4096. Divide the other debt across
        // distinct queues so every earlier reservation remains legal.
        for (int offset = 1; elsewhere != 0; offset++) begin
            int peer_held;
            if (offset >= ports * CLASS_COUNT)
                $fatal(1, "Not enough queues to distribute the planned borrowing");
            peer_held = elsewhere < 16 * point.demand ? elsewhere : 16 * point.demand;
            populate((qid + offset) % (ports * CLASS_COUNT), peer_held, plan, frame);
            elsewhere -= peer_held;
        end
        source_lane = int'(plan.publisher);
        peer_lane = int'(plan.abort_source);
        if (prefix_mode != 0) begin
            peer_lane = int'(observed.settled.admit_cursor);
            source_lane = (peer_lane + 1 + int'(plan.publisher) % (ports - 1)) % ports;
            offers[peer_lane] = wire_word(60, 0, plan, frame+1, 0, peer_qid);
        end
        length = 64*point.demand;
        offers[source_lane] = wire_word(length, 0, plan, frame, 0, qid);
        sample_edge();
        offers = '0;
        sample_edge();
        actual = observed.pins;
        target_rank = int'(prefix_mode != 0);
        if (!actual.decision[target_rank].present ||
            int'(actual.decision[target_rank].ingress_port) != source_lane ||
            int'(actual.decision[target_rank].demand) != point.demand ||
            int'(actual.decision[target_rank].qid) != qid || int'(actual.old.pool.held[qid]) != point.held ||
            (prefix_mode != 0 && (!actual.reserve[0].present || int'(actual.reserve[0].qid) != peer_qid)))
            $fatal(1, "Dynamic target did not reach its checked old state and grant prefix");
        target_old = int'(actual.old.pool.held[qid]) + int'(prefix_mode == 1);
        old_excess = target_old > point.minimum ? target_old - point.minimum : 0;
        next_excess = target_old + point.demand - point.minimum;
        if (next_excess > 0) begin
            for (int q = 0; q < ports*CLASS_COUNT; q++) begin
                int held;
                held = int'(actual.old.pool.held[q]) + int'(prefix_mode != 0 && q == peer_qid);
                if (int'(actual.policy.minimum[q]) > held)
                    protected_free += int'(actual.policy.minimum[q]) - held;
            end
            measured_post = int'(actual.old.pool.unreserved) - target_rank - protected_free -
                            (next_excess - old_excess);
            bound = point.alpha * measured_post / 256;
            relation = measured_post <= 0 || next_excess > bound ? 2 : int'(next_excess == bound);
            if (measured_post != point.post || relation != point.relation)
                $fatal(1, "Dynamic target did not reach planned post-credit/comparison boundary");
        end else begin
            if (point.relation != 3)
                $fatal(1, "Dynamic target did not cross its minimum as planned");
        end
        if (actual.reserve[target_rank].present != (point.relation != 2))
            $fatal(1, "Dynamic boundary did not produce the planned checked decision");
        reserve_delta = target_rank + (actual.reserve[target_rank].present ? point.demand : 0);
        if (int'(observed.settled.pool.unreserved) != int'(actual.old.pool.unreserved) - reserve_delta)
            $fatal(1, "Dynamic target failed settled prefix conservation");
        // Even rejected candidates finish their real captured ingress frame.
        if (prefix_mode != 0)
            send_tail(peer_lane, 1, 60, plan, frame+1, 0, peer_qid);
        send_tail(source_lane, 1, length, plan, frame, 0, qid);
        stop_when_drained(populated_drain_bound());
        triggered++;
    endtask

    task shape_boundaries(ingress_dynamic_plan plan);
        for (int full = 0; full < 2; full++) begin
            run_boundary(plan, '{0, 2, full != 0 ? capacity-2 : 0, 0, 1, 0, 3});
            run_boundary(plan, '{0, 1, full != 0 ? capacity-1 : 0, 0, 1, 0, 3});
            run_boundary(plan, '{256, 1, full != 0 ? capacity-1 : capacity-2, 0, 3,
                                  full != 0 ? -2 : -1, 2});
            run_boundary(plan, '{256, 1, full != 0 ? capacity-1 : capacity-2, 1, 2,
                                  full != 0 ? -2 : -1, 2});
            protected_shapes += 4;
        end
        run_boundary(plan, '{256, 1, capacity-2, 0, 2, 0, 2});
        run_boundary(plan, '{256, 1, capacity-2, 1, 1, 0, 2});
        run_boundary(plan, '{256, 1, capacity-3, 1, 1, 1, 1});
        run_boundary(plan, '{256, 1, capacity-3, 2, 1, 0, 2});
        run_boundary(plan, '{256, 1, capacity-4, 2, 1, 1, 2});
        run_boundary(plan, '{256, 1, capacity-4, 0, 2, 2, 0});
        run_boundary(plan, '{256, 1, capacity-3, 0, 2, 1, 1});
        run_boundary(plan, '{64, 1, capacity-3, 0, 2, 1, 2});
        run_boundary(plan, '{512, 1, capacity-4, 2, 3, -1, 2});
        // With no protected reservations, zero post-shared cells
        // is possible with old U equal to the requested maximum.
        run_boundary(plan, '{256, 0, 0, 0, max_frame/64, 0, 2}, 0, capacity-max_frame/64);
        run_boundary(plan, '{256, 0, 0, 1, max_frame/64, 0, 2}, 0, capacity-max_frame/64-1);
        protected_shapes += 11;
    endtask

    task prefix_boundaries(ingress_dynamic_plan plan);
        // Select backing apart from the different-queue predecessor. Each
        // paired prefix is constructed so that predecessor itself is legal.
        plan.backing_offset = 2;
        for (int mode = 1; mode <= 2; mode++) begin
            for (int relation = 0; relation < 3; relation++) begin
                int excess, post, alpha;
                excess = mode == 1 ? 2 : 1;
                alpha = 256;
                post = excess + 1 - relation;
                if (post == 0) begin
                    post = 1;
                    alpha = 128;
                end
                run_boundary(plan, '{alpha, 0, capacity-post-2, 0, 1, post, relation}, mode);
            end
        end
    endtask

    task randomized_crossing(ingress_dynamic_plan plan);
        int room, alpha, relation, minimum, space_limit;
        relation = int'(plan.boundary) % 3;
        space_limit = capacity-3 < 511 ? capacity-3 : 511;
        room = 1 + int'(plan.remainder_origin) % space_limit;
        alpha = relation == 2 ? 0 : ((relation == 0 ? 512 : 256) + room - 1) / room;
        space_limit = capacity-room-1 < max_frame/64-1 ? capacity-room-1 : max_frame/64-1;
        minimum = 1 + int'(plan.payload_seed[7:0]) % space_limit;
        run_boundary(plan, '{alpha, minimum, capacity-room-minimum-1,
                              0, minimum+1, room, relation});
    endtask

    task body();
        ingress_dynamic_plan plan;
        boundary_t point;
        bit random_run;
        plan = new;
        plan.ports = ports;
        plan.cells = capacity;
        random_run = workload_name == "targeted_dynamic_random";
        active_budget = 256;
        begin_targets();
        for (int i = 0; i < 48; i++) begin
            if (random_run) begin
                if (plan.randomize() != 1)
                    $fatal(1, "Could not solve dynamic boundary dimensions");
            end else begin
                plan.boundary = 6'(i);
                plan.remainder_origin = 1;
                plan.backing_offset = 2;
                plan.publisher = 0;
                plan.abort_source = 1;
                plan.egress = 0;
                plan.traffic_class = 0;
                plan.tag_seed = 16'h3ddd;
                plan.payload_seed = 32'h17c911ae;
            end
            if (locate_rounding(plan, point)) begin
                run_boundary(plan, point);
                rounding++;
            end
            if (random_run)
                randomized_crossing(plan);
        end
        if (!random_run) begin
            shape_boundaries(plan);
            prefix_boundaries(plan);
            if (capacity == 1024) begin
                run_boundary(plan, '{4096, 0, 0, 0, 1, 1023, 0});
                // With no minima and alpha 1, floor(S/256) is three
                // at each of these five legal old-held boundaries.
                run_boundary(plan, '{1, 0, 0, 0, 3, 1021, 1});
                run_boundary(plan, '{1, 0, 0, 0, 4, 1020, 2});
                run_boundary(plan, '{1, 0, 0, 1, 1, 1022, 0});
                run_boundary(plan, '{1, 0, 0, 1, 2, 1021, 1});
                run_boundary(plan, '{1, 0, 0, 1, 3, 1020, 2});
            end
        end
        if (active_seen < active_budget || rounding == 0 || (!random_run && protected_shapes != 19))
            $fatal(1, "Dynamic workload failed its mandatory checks");
        $display("TM18_TARGETED_DYNAMIC epochs=%0d rounding=%0d independent_random=%0b active=%0d",
                 triggered, rounding, random_run, active_seen);
    endtask
endclass
