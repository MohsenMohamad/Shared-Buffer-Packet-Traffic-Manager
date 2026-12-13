task automatic exchange_witness(bit local_issue);
    int target, peer_binding;
    int scratch_desc;
    pins.ready = '0;
    load_frame(0, 0, 129, 7);
    load_frame(0, 1, 192, 7);
    load_frame(1, 0, 60, 2);
    scratch_desc = 3;
    pins.binding[0] = prepared[0][0];
    commit_bindings();
    until_remaining(0, 10);
    pins.ready = '0;
    pins.binding[0] = prepared[0][1];
    commit_bindings();

    // Three more reads start on b+1. For L=2 the exchange with local
    // issue needs a peer grant between the fifth and sixth local reads.
    target = local_issue ? 2 + latency : 3 + latency;
    peer_binding = local_issue ? (latency == 2 ? 2 : -1) : target - 1;
    for (int offset = 1; offset <= target; offset++) begin
        if (stage == 2) begin
            if (offset == peer_binding - 1) extra_pins.publication = prepared[1][0];
        end else if (offset == peer_binding) pins.binding[1] = prepared[1][0];
        if (offset == target) begin
            pins.ready[0] = 1;
            pins.write_cell = '{1, address_at(scratch_desc, 0), payload(72, 0),
                desc_id_t'(scratch_desc), 0, 0, '0};
        end
        step();
    end
    if (peer_binding == -1) begin
        if (stage == 2) extra_pins.publication = prepared[1][0];
        else pins.binding[1] = prepared[1][0];
    end
    pins.cleanup = '{1, 1, address_at(scratch_desc, 0), desc_id_t'(scratch_desc), 4'd4};
    step();
    drain_owners();
endtask

task automatic promotion_with_capture(bit ready_after);
    pins.ready = '0;
    load_frame(0, 0, 64, 12);
    load_frame(0, 1, 60, 13);
    pins.binding[0] = prepared[0][0];
    commit_bindings();
    until_remaining(0, 1);
    pins.ready = '0;
    pins.binding[0] = prepared[0][1];
    commit_bindings();
    repeat (latency) step();
    pins.ready[0] = 1;
    step();
    pins.ready[0] = ready_after;
    step();
    drain_owners();
endtask

task automatic link_overlap_and_reuse();
    cell_id_t abort_head, abort_tail, append_head, append_tail, released;
    pins.ready = '0;
    load_frame(0, 0, 65, 0);
    load_frame(1, 0, 65, 1);
    abort_head = address_at(2, 0);
    abort_tail = address_at(2, 1);
    append_head = address_at(1, 0);
    append_tail = address_at(1, 1);
    released = address_at(0, 0);
    pins.write_cell = '{1, append_head, payload(32, 0), 8'd1, 0, 0, '0};
    step();
    pins.binding[0] = prepared[0][0];
    commit_bindings();
    pins.abort_lookup = '{1, abort_head, '0};
    pins.cleanup = '{1, 0, abort_head, 8'd2, 4'd4};
    pins.write_cell = '{1, append_tail, payload(32, 1), 8'd1, 1, 1, append_head};
    step();
    pins.cleanup = '{1, 1, abort_tail, 8'd2, 4'd4};
    step();
    pins.cleanup = '{1, 0, append_head, 8'd1, 4'd0};
    step();
    pins.cleanup = '{1, 1, append_tail, 8'd1, 4'd0};
    step();
    until_remaining(0, 1);
    pins.ready = '0;
    pins.write_cell = '{1, released, payload(144, 0), 8'd2, 0, 0, '0};
    step();
    step();
    pins.binding[1] = '{1, 8'd2, released, 5'd1, '{0, 1, 1, 16'd64, 16'h5555, 0, 0}};
    commit_bindings();
    pins.ready[1] = 1;
    repeat (latency+12) step();
    drain_owners();
endtask

task automatic latency_pattern();
    pins.ready = '0;
    load_frame(0, 0, 64, 0);
    load_frame(1, 0, 64, 0);
    load_frame(0, 1, 64, 1);
    pins.binding[0] = prepared[0][0];
    pins.binding[1] = prepared[1][0];
    commit_bindings();
    repeat (2) step();
    pins.binding[0] = prepared[0][1];
    commit_bindings();
    repeat (latency+2) step();
    drain_owners();
endtask

task automatic idle_rotation();
    pins.ready = '0;
    load_frame(0, 0, 60, 4);
    pins.binding[0] = prepared[0][0];
    commit_bindings();
    drain_owners();
    pins.running = 0;
    repeat (3) step();
    pins.running = 1;
    if (stage == 2) begin
        int peer;
        step();
        // Scalar publication cannot bind two empty lanes at once. Queue
        // the successors behind two stalled 17-beat active frames, then
        // open both 16-beat binding windows on the same acceptance edge.
        peer = ports-1;
        pins.ready = '0;
        load_frame(0, 0, 129, 5);
        load_frame(peer, 0, 129, 6);
        load_frame(0, 1, 60, 8);
        load_frame(peer, 1, 60, 9);
        pins.binding[0] = prepared[0][0];
        pins.binding[peer] = prepared[peer][0];
        commit_bindings();
        pins.binding[0] = prepared[0][1];
        pins.binding[peer] = prepared[peer][1];
        commit_bindings();
        repeat (ports+latency+6) step();
        pins.ready[0] = 1;
        pins.ready[peer] = 1;
        step();
        pins.ready = '0;
        repeat (ports+latency+3) step();
        drain_owners();
        return;
    end
    pins.ready = '0;
    load_frame(0, 0, 60, 5);
    load_frame(1, 0, 60, 6);
    pins.binding[0] = prepared[0][0];
    pins.binding[1] = prepared[1][0];
    commit_bindings();
    step();
    drain_owners();
endtask

task automatic bind_at_fifteen();
    pins.ready = 0;
    load_frame(0, 0, 129, 21);
    load_frame(0, 1, 60, 22);
    pins.binding[0] = prepared[0][0];
    commit_bindings();
    until_remaining(0, 15);
    pins.binding[0] = prepared[0][1];
    commit_bindings();
    drain_owners();
endtask
