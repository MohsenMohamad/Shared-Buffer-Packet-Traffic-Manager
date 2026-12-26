class ingress_prefix_sequence extends ingress_admission_sequence;
    typedef enum {ACCEPT_HEADER, REJECT_ROUTE, REJECT_LENGTH, REJECT_PERMANENT,
                  EXHAUST_DESCRIPTORS, EXHAUST_CELLS, REJECT_TEMPORARY} target_t;
    typedef struct packed {
        int position, prior_grants, return_mask, limit_relation;
        target_t target;
        bit same_queue_first;
    } prefix_case_t;

    function new(string name = "ingress_prefix_sequence");
        super.new(name);
    endfunction

    // Fill using real, independent ingress lanes. Each wave is completely
    // published before its successor starts. TX readiness remains low.
    task populate_wave(ingress_admission_plan plan, int qid, int count,
                       input int lengths[PORTS], ref int tag_index);
        int longest, published;
        bit [PORTS-1:0] seen;
        for (int j = 0; j < count; j++)
            if (lengths[j] > longest)
                longest = lengths[j];
        for (int beat = 0; beat < longest/8; beat++) begin
            offers = '0;
            for (int j = 0; j < count; j++)
                if (beat*8 < lengths[j])
                    offers[(int'(plan.first_owner)+j) % ports] =
                        wire_word(lengths[j], beat, plan, tag_index+j, 0, qid);
            sample_edge();
            collect_publication(qid, plan.tag_seed, tag_index, count, seen);
        end
        offers = '0;
        for (int tick = 0; tick < 2*PORTS+4; tick++) begin
            sample_edge();
            collect_publication(qid, plan.tag_seed, tag_index, count, seen);
            published = $countones(seen);
            if (published == count) begin
                tag_index += count;
                return;
            end
        end
        $fatal(1, "Prefix preparation did not publish all %0d old owners", count);
    endtask

    function automatic void collect_publication(int qid, logic [15:0] seed, int first_tag,
                                                 int count, ref bit [PORTS-1:0] seen);
        int tag_offset;
        if (!observed.pins.publication.present)
            return;
        tag_offset = (int'(observed.pins.publication.tag_value) ^ int'(seed)) - first_tag;
        if (int'(observed.pins.publication.qid) != qid || !(tag_offset inside {[0:count-1]}) || seen[tag_offset])
            $fatal(1, "Prefix preparation observed an unexpected publication");
        seen[tag_offset] = 1;
    endfunction

    task establish_supply(ingress_admission_plan plan, prefix_case_t goal, int qid,
                          int pending_cleanup_credit);
        int frames, cells, tag_index;
        tag_index = 64;
        if (goal.target == EXHAUST_DESCRIPTORS) begin
            frames = int'(observed.settled.pool.free_desc) - goal.prior_grants - pending_cleanup_credit;
            if (frames < 0 || int'(observed.settled.pool.unreserved) < frames + pending_cleanup_credit)
                $fatal(1, "Prefix descriptor setup would exhaust both pools");
        end else if (goal.target == EXHAUST_CELLS) begin
            cells = int'(observed.settled.pool.unreserved) - goal.prior_grants - pending_cleanup_credit;
            if (cells < 0 || (cells + max_frame/64 - 1)/(max_frame/64) + pending_cleanup_credit +
                            goal.prior_grants >= int'(observed.settled.pool.free_desc))
                $fatal(1, "Prefix cell setup could not retain descriptor headroom");
        end
        while (frames != 0 || cells != 0) begin
            int lengths[PORTS];
            int wave;
            for (int j = 0; j < ports; j++) begin
                int demand;
                if (frames != 0) begin
                    demand = 1;
                    frames--;
                end else if (cells != 0) begin
                    demand = cells < max_frame/64 ? cells : max_frame/64;
                    cells -= demand;
                end else
                    break;
                lengths[j] = 64 * demand;
                wave++;
            end
            populate_wave(plan, qid, wave, lengths, tag_index);
        end
    endtask

    task check_prefix(ingress_admission_plan plan, prefix_case_t goal);
        int qid, prior_qid, filler_qid, retire_qid, must_hold, cleanup_lane, nlanes;
        int first_offset, order[PORTS], packet_length[PORTS], packet_queue[PORTS];
        int prefix_rotation, rank, return_mask;
        bit [PORTS-1:0] retire;
        disposition_code_t expected_reason;
        edge_t e;
        qid = CLASS_COUNT*int'(plan.egress) + int'(plan.traffic_class);
        prior_qid = (qid+1) % (ports*CLASS_COUNT);
        filler_qid = (qid+2) % (ports*CLASS_COUNT);
        retire_qid = (qid+CLASS_COUNT) % (ports*CLASS_COUNT);
        must_hold = int'((goal.target == REJECT_TEMPORARY && !goal.same_queue_first) ||
                         goal.limit_relation == 2);
        current_policy = defaults();
        if (goal.target inside {REJECT_TEMPORARY, REJECT_PERMANENT} || goal.limit_relation inside {1, 2})
            current_policy.limit[qid] = 11'd1;
        offers = '0;
        sample_edge();
        if (goal.return_mask inside {1, 3})
            publish_owner(plan, retire_qid, goal.return_mask == 1 ? 128 : 60, 1);
        if (must_hold != 0)
            publish_owner(plan, qid, 60, 2);
        establish_supply(plan, goal, filler_qid, int'(goal.return_mask == 2));
        if (goal.return_mask inside {1, 3} && physical_sink != null)
            arm_cell_return(retire_qid / CLASS_COUNT, plan.tag_seed ^ 16'd1, goal.return_mask == 3);
        if (goal.return_mask == 2) begin
            // The abort-mark decision moves the cursor to the first
            // position of the next scan. Its cleanup returns only credit.
            cleanup_lane = (int'(plan.origin)+ports-1) % ports;
            offers[cleanup_lane] = wire_word(60, 0, plan, 3, 0, filler_qid);
            offers[cleanup_lane].beat.keep = 0;
            offers[cleanup_lane].beat.last = 1;
            sample_edge();
            offers = '0;
        end else
            establish_cursor(plan);

        nlanes = ports - int'(goal.return_mask == 2);
        first_offset = int'(plan.payload_seed[7:0]) % (nlanes - goal.position);
        prefix_rotation = goal.same_queue_first ? 0 : int'(plan.scenario);
        for (int at = 0; at <= goal.position; at++) begin
            int lane;
            lane = (int'(plan.origin) + first_offset + at) % ports;
            order[at] = lane;
            packet_queue[lane] = at == goal.position || (at == 0 && goal.same_queue_first) ? qid : prior_qid;
            packet_length[lane] = 60;
            if (at == goal.position && goal.target == REJECT_LENGTH)
                packet_length[lane] = 0;
            if (at == goal.position && goal.target == REJECT_PERMANENT)
                packet_length[lane] = 65;
            if (at < goal.position && (at + prefix_rotation) % goal.position >= goal.prior_grants &&
                plan.malformed_neighbor[lane])
                packet_length[lane] = 0;
            offers[lane] = wire_word(packet_length[lane], 0, plan, 1024+lane, 0, packet_queue[lane]);
            if ((at == goal.position && goal.target == REJECT_ROUTE) ||
                (at < goal.position && (at + prefix_rotation) % goal.position >= goal.prior_grants &&
                 !plan.malformed_neighbor[lane]))
                offers[lane].metadata.destination = 8'(ports);
        end
        sample_edge();
        if (goal.return_mask == 2 && (!observed.pins.abort_mark[cleanup_lane].present ||
            observed.pins.abort_mark[cleanup_lane].assigned_cells != 0))
            $fatal(1, "Admission overlap did not prepare a zero-cell cleanup owner");
        offers = '0;
        retire = '0;
        if (goal.return_mask inside {1, 3})
            retire[retire_qid / CLASS_COUNT] = 1;
        sample_edge(retire);
        e = observed.pins;
        if (goal.return_mask inside {1, 3} &&
            (!e.pool_return[retire_qid / CLASS_COUNT].has_cell ||
             e.pool_return[retire_qid / CLASS_COUNT].done != (goal.return_mask == 3) ||
             int'(e.pool_return[retire_qid / CLASS_COUNT].qid) != retire_qid))
            $fatal(1, "Admission prefix missed the planned physical return at edge %0d", e.pre_edge);
        case (goal.target)
            REJECT_ROUTE: expected_reason = BAD_ROUTE;
            REJECT_LENGTH: expected_reason = BAD_LENGTH;
            EXHAUST_CELLS: expected_reason = NO_CELLS;
            EXHAUST_DESCRIPTORS: expected_reason = NO_DESCRIPTOR;
            REJECT_TEMPORARY, REJECT_PERMANENT: expected_reason = QUEUE_LIMIT;
            default: expected_reason = COMMITTED;
        endcase
        for (int at = 0; at <= ports; at++) begin
            if (e.pool_return[at].has_cell)
                return_mask |= 1;
            if (e.pool_return[at].done)
                return_mask |= 2;
        end
        for (int at = 0; at <= goal.position; at++) begin
            if (!e.decision[at].present || int'(e.decision[at].ingress_port) != order[at])
                $fatal(1, "Admission prefix did not scan the planned physical lanes");
            if (at < goal.position)
                rank += int'(e.reserve[at].present);
        end
        if (int'(e.old.admit_cursor) != int'(plan.origin) || rank != goal.prior_grants ||
            return_mask != goal.return_mask || e.decision[goal.position].reason != expected_reason ||
            e.reserve[goal.position].present != (goal.target == ACCEPT_HEADER) ||
            (goal.target == EXHAUST_CELLS && int'(e.old.pool.unreserved) != goal.prior_grants) ||
            (goal.target == EXHAUST_DESCRIPTORS && int'(e.old.pool.free_desc) != goal.prior_grants))
            $fatal(1, "Admission prefix miss at edge %0d position=%0d rank=%0d/%0d return=%0d/%0d reason=%0d/%0d",
                   e.pre_edge, goal.position, rank, goal.prior_grants, return_mask, goal.return_mask,
                   e.decision[goal.position].reason, expected_reason);
        for (int lane = 0; lane < ports; lane++)
            if (packet_length[lane] > 8)
                send_tail(lane, 1, packet_length[lane], plan, 1024+lane, 0, packet_queue[lane]);
        stop_when_drained(populated_drain_bound());
        batches++;
    endtask

    task cursor_boundaries(ingress_admission_plan plan, bit random_run, output int checked_cases);
        checked_cases = 0;
        for (int position = int'(random_run); position < (random_run ? ports : 1); position++)
            for (int cursor = 0; cursor < ports; cursor++)
                for (int offset = position; offset < ports; offset++)
                    for (int first_reject = 0; first_reject < 2; first_reject++) begin
                        int earlier, first_offset;
                        target_t target;
                        if (random_run && plan.randomize() != 1)
                            $fatal(1, "Could not solve the cursor witness placement");
                        first_offset = offset - position;
                        target = position == 0 && first_reject != 0 ? REJECT_ROUTE : ACCEPT_HEADER;
                        earlier = position > 0 ? position - first_reject : 0;
                        plan.origin = cursor;
                        plan.payload_seed[7:0] = 8'(first_offset);
                        plan.scenario = 5'(position > 0 && first_reject != 0 ? position-1 : 0);
                        check_prefix(plan, '{position, earlier, 0, 0, target, 0});
                        checked_cases++;
                    end
    endtask

    task body();
        ingress_admission_plan plan;
        prefix_case_t cases[$];
        bit random_run, expanded;
        int cursor_cases;
        plan = new;
        plan.ports = ports;
        random_run = workload_name inside {"targeted_prefix_random", "targeted_primary_prefix_random"};
        expanded = workload_name inside {"targeted_primary_prefix_directed", "targeted_primary_prefix_random"};
        if (expanded && ports != 4)
            $fatal(1, "This admission expansion requires the four-ingress profile");
        active_budget = 256;
        for (int position = 0; position < ports; position++)
            for (int rank = 0; rank <= position; rank++)
                for (int result = int'(ACCEPT_HEADER); result <= int'(REJECT_TEMPORARY); result++)
                    for (int mask = 0; mask < 4; mask++) begin
                        bit scarce;
                        scarce = result inside {int'(EXHAUST_DESCRIPTORS), int'(EXHAUST_CELLS)};
                        if (mask == 2 && position == ports-1)
                            continue;
                        if (random_run && (!(scarce || result == int'(ACCEPT_HEADER)) ||
                                           (rank < position && mask == 0)))
                            continue;
                        if (ports > 2) begin
                            bit covered_by_first_grid;
                            covered_by_first_grid = !scarce || rank == position || (rank == 0 && mask == 1);
                            if (expanded == covered_by_first_grid)
                                continue;
                        end
                        cases.push_back('{position, rank, mask, 0, target_t'(result), 0});
                    end
        if (random_run)
            cases.shuffle();
        else if (expanded) begin
            // A valid earlier decision on the same queue can coexist
            // with a grant or decline on a distinct queue.
            for (int position = 1; position < ports; position++)
                for (int prior_queues = 1; prior_queues <= 2 && prior_queues <= position; prior_queues++)
                    for (int result = int'(ACCEPT_HEADER); result <= int'(REJECT_TEMPORARY); result++)
                        if (!(result inside {int'(REJECT_ROUTE), int'(REJECT_LENGTH)}))
                            cases.push_back('{position, prior_queues, 0, 0, target_t'(result), 1});
        end else begin
            cases.push_back('{0, 0, 0, 1, EXHAUST_CELLS, 0});
            cases.push_back('{0, 0, 0, 1, EXHAUST_DESCRIPTORS, 0});
            cases.push_back('{0, 0, 0, 2, EXHAUST_DESCRIPTORS, 0});
        end
        begin_targets();
        foreach (cases[index]) begin
            if (random_run) begin
                if (plan.randomize() != 1)
                    $fatal(1, "Could not solve the physical admission prefix placement");
            end else begin
                plan.origin = index % ports;
                plan.first_owner = (index+1) % ports;
                plan.egress = 0;
                plan.traffic_class = 0;
                plan.tag_seed = 16'he358;
                plan.payload_seed = 32'h6292d200;
                plan.malformed_neighbor = 4'b0101;
                plan.scenario = 5'(index % 25);
            end
            check_prefix(plan, cases[index]);
        end
        if (expanded)
            cursor_boundaries(plan, random_run, cursor_cases);
        if (batches != cases.size() + cursor_cases || active_seen < active_budget)
            $fatal(1, "Admission prefix campaign omitted a checked batch or drain");
        $display("TM18_TARGETED_PREFIX batches=%0d independent_random=%0b active=%0d",
                 batches, random_run, active_seen);
    endtask
endclass
