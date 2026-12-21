class ingress_admission_plan extends ingress_ecn_plan;
    randc bit [4:0] scenario;
    rand bit [PORTS-1:0] lane_mask;
    rand bit [PORTS-1:0] same_queue;
    rand bit [PORTS-1:0] malformed_neighbor;
    rand int unsigned origin;
    rand int unsigned physical_return;
    rand int unsigned first_owner;

    constraint admissible_batch {
        scenario < 25;
        origin < ports;
        lane_mask != 0;
        (int'(lane_mask) >> ports) == 0;
        physical_return < 3;
        first_owner < ports;
    }

    function new(string name = "ingress_admission_plan");
        super.new(name);
    endfunction
endclass

class ingress_admission_sequence extends ingress_targeted_workload;
    int batches;

    function new(string name = "ingress_admission_sequence");
        super.new(name);
    endfunction

    task establish_cursor(ingress_admission_plan plan);
        int predecessor = (int'(plan.origin) + ports - 1) % ports;
        offers[predecessor] = wire_word(0, 0, plan, 0, 0);
        sample_edge();
        offers = '0;
        sample_edge();
        if (!observed.pins.decision[0].present || observed.pins.decision[0].reason != BAD_LENGTH ||
            int'(observed.settled.admit_cursor) != int'(plan.origin))
            $fatal(1, "Admission rotation prefix did not establish its checked origin");
    endtask

    task publish_owner(ingress_admission_plan plan, int queue_id, int length, int ordinal);
        send_tail((int'(plan.first_owner) + ordinal) % ports, 0, length, plan, ordinal, 0, queue_id);
        wait_old_owner(queue_id, plan.tag_seed ^ 16'(ordinal), 0);
    endtask

    task drive_batch(ingress_admission_plan plan, int target, int peer, int demand,
                     int retire_qid, int expected_return, bit check_first, disposition_code_t expected,
                     int old_cells = -1, int old_descriptors = -1);
        int count, first_lane, first_kind;
        int lengths[PORTS];
        int queues[PORTS];
        bit [PORTS-1:0] retire;
        edge_t actual;
        if (expected_return != 0 && physical_sink != null)
            arm_cell_return(retire_qid / CLASS_COUNT, plan.tag_seed ^ 16'd1, expected_return == 2);
        // The planner varies physical holes separately from position and
        // queue relationship. Ordinals come from sampled scan order.
        first_lane = -1;
        for (int i = 0; i < ports; i++) begin
            int lane = (int'(plan.origin) + i) % ports;
            if (!plan.lane_mask[lane])
                continue;
            queues[lane] = plan.same_queue[lane] || count == 0 ? target : peer;
            lengths[lane] = count == 0 ? 64*demand : (plan.malformed_neighbor[lane] ? 0 : 60);
            if (count == 0) begin
                first_lane = lane;
                first_kind = int'(plan.scenario) / 5;
                if (check_first && first_kind == 1)
                    lengths[lane] = 0;
            end
            offers[lane] = wire_word(lengths[lane], 0, plan, 1024+lane, 0, queues[lane]);
            if (count == 0 && check_first && first_kind == 2)
                offers[lane].metadata.destination = 8'(ports);
            count++;
        end
        sample_edge();
        offers = '0;
        retire = '0;
        if (expected_return != 0)
            retire[retire_qid / CLASS_COUNT] = 1;
        sample_edge(retire);
        actual = observed.pins;
        if (int'(actual.old.admit_cursor) != int'(plan.origin) ||
            int'(actual.decision[0].ingress_port) != first_lane ||
            (old_cells >= 0 && int'(actual.old.pool.unreserved) != old_cells) ||
            (old_descriptors >= 0 && int'(actual.old.pool.free_desc) != old_descriptors) ||
            (check_first && actual.decision[0].reason != expected))
            $fatal(1, "Admission epoch missed the sampled plan at edge %0d scenario=%0d first=%0d reason=%0d",
                   actual.pre_edge, plan.scenario, first_lane, actual.decision[0].reason);
        if (expected_return != 0 &&
            (!actual.pool_return[retire_qid / CLASS_COUNT].has_cell ||
             actual.pool_return[retire_qid / CLASS_COUNT].done != (expected_return == 2) ||
             int'(actual.pool_return[retire_qid / CLASS_COUNT].qid) != retire_qid))
            $fatal(1, "Admission epoch missed the simultaneous physical return mask");
        count = 0;
        for (int i = 0; i < ports; i++) begin
            int lane = (int'(plan.origin) + i) % ports;
            if (!plan.lane_mask[lane])
                continue;
            if (!actual.decision[count].present || int'(actual.decision[count].ingress_port) != lane)
                $fatal(1, "Checked admission batch lost an offered decision or filled a physical hole");
            count++;
        end
        if (count < ports && actual.decision[count].present)
            $fatal(1, "Unexpected decision after expected admission batch");
        for (int p = 0; p < ports; p++)
            if (lengths[p] > 8)
                send_tail(p, 1, lengths[p], plan, 1024+p, 0, queues[p]);
        // Physical storage serializes up to eight transfers per cell. The
        // component caller returns whole cells on a single sampled edge.
        stop_when_drained((physical_sink != null ? 10 : 2)*capacity+32);
        batches++;
    endtask

    task ordinary_batch(ingress_admission_plan plan);
        int qid, retire_qid, mode, demand, peer;
        disposition_code_t expected;
        qid = CLASS_COUNT*int'(plan.egress) + int'(plan.traffic_class);
        // Use a different egress for the retirement owner. This leaves the
        // target queue's prior population under independent control.
        retire_qid = (qid + CLASS_COUNT) % (ports*CLASS_COUNT);
        peer = (qid+1) % (ports*CLASS_COUNT);
        mode = int'(plan.scenario)/5;
        current_policy = defaults();
        demand = 1 + (int'(plan.scenario) % 2);
        expected = disposition_code_t'(0);
        case (mode)
            1: expected = BAD_LENGTH;
            2: expected = BAD_ROUTE;
            3: begin
                demand = 2;
                current_policy.limit[qid] = 1;
                expected = QUEUE_LIMIT;
            end
            4: begin
                demand = 1;
                current_policy.limit[qid] = 1;
                expected = QUEUE_LIMIT;
            end
            default: current_policy.limit[qid] = 11'(demand + (int'(plan.scenario) % 3));
        endcase
        offers = '0;
        sample_edge();
        if (mode == 4)
            publish_owner(plan, qid, 60, 31);
        if (plan.physical_return != 0)
            publish_owner(plan, retire_qid, plan.physical_return == 1 ? 128 : 60, 1);
        establish_cursor(plan);
        drive_batch(plan, qid, peer, demand, retire_qid, int'(plan.physical_return), 1, expected);
    endtask

    task scarce_batch(ingress_admission_plan plan, bit descriptors, int available, int demand);
        int owners, cells_held, used, frame, initial_descriptors, qid, return_kind;
        disposition_code_t expected;
        current_policy = defaults();
        offers = '0;
        sample_edge();
        initial_descriptors = int'(observed.settled.pool.free_desc);
        qid = CLASS_COUNT*int'(plan.egress) + int'(plan.traffic_class);
        owners = initial_descriptors - available;
        cells_held = capacity - available;
        frame = 1;
        used = 0;
        while (descriptors ? frame <= owners : used < cells_held) begin
            int cells;
            if (descriptors) begin
                cells = 1;
                if (capacity == 1024 && frame > 1 && plan.same_queue[frame % ports])
                    cells = 2;
            end else begin
                // Retain one single-cell owner for an actual same-edge
                // descriptor and physical return from otherwise full credit.
                int remaining = cells_held - used;
                int keep_descriptor = remaining - (initial_descriptors - frame - 1) * (max_frame/64);
                cells = remaining;
                if (frame == 1)
                    cells = 1;
                else if (cells > max_frame/64)
                    cells = max_frame/64 - int'(plan.same_queue[frame % ports]);
                if (cells < keep_descriptor)
                    cells = keep_descriptor;
            end
            publish_owner(plan, qid, cells*64, frame);
            used += cells;
            frame++;
        end
        if (!descriptors && observed.settled.pool.free_desc == 0)
            $fatal(1, "Cell scarcity setup also exhausted descriptors");
        establish_cursor(plan);
        expected = descriptors && available == 0 ? NO_DESCRIPTOR :
                   !descriptors && available < demand ? NO_CELLS : disposition_code_t'(0);
        plan.scenario = 0;
        return_kind = 2;
        drive_batch(plan, qid, (qid+1) % (ports*CLASS_COUNT), demand, qid, return_kind, 1, expected,
                    descriptors ? -1 : available, descriptors ? available : -1);
    endtask

    task body();
        ingress_admission_plan plan;
        bit random_run;
        plan = new;
        plan.ports = ports;
        random_run = workload_name == "targeted_admission_random";
        active_budget = 512;
        begin_targets();
        for (int i = 0; i < 25; i++) begin
            if (random_run) begin
                if (plan.randomize() != 1)
                    $fatal(1, "Could not solve the admission batch");
            end else begin
                plan.scenario = 5'(i);
                plan.origin = i % ports;
                plan.first_owner = (i+1) % ports;
                plan.lane_mask = 4'b1111 >> (PORTS-ports);
                if (i % 2 != 0)
                    plan.lane_mask[(i+1) % ports] = 0;
                plan.same_queue = 4'b0101;
                plan.malformed_neighbor = 4'b1000;
                plan.egress = 0;
                plan.traffic_class = 1;
                plan.physical_return = i % 3;
                plan.tag_seed = 16'h02ff;
                plan.payload_seed = 32'hab178bde;
            end
            ordinary_batch(plan);
        end
        for (int supply = 0; supply <= 3; supply++) begin
            if (random_run && plan.randomize() != 1)
                $fatal(1, "Could not solve the scarce admission population");
            plan.lane_mask |= 4'b1111 >> (PORTS-ports);
            if (supply < 2)
                scarce_batch(plan, 1, supply, 1);
            else
                scarce_batch(plan, 0, supply == 2 ? 0 : 1, supply-1);
        end
        if (batches != 29 || active_seen < active_budget)
            $fatal(1, "Admission targeted workload did not complete all checked batches");
        $display("TM18_TARGETED_ADMISSION batches=%0d independent_random=%0b active=%0d",
                 batches, random_run, active_seen);
    endtask
endclass
