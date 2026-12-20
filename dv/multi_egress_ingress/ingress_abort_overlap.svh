    class ingress_abort_overlap extends ingress_workload;
        function new(string name = "abort_overlap");
            super.new(name);
        endfunction

        function ingress_source_packet frame(int length, int malformed_beat, bit [31:0] seed);
            ingress_source_packet source_packet = new;
            source_packet.length = length;
            source_packet.header = '{16'(length), 8'd0, 8'd0, 16'd9, 2'b01};
            source_packet.data_seed = seed;
            source_packet.fault_at = malformed_beat;
            source_packet.corruption = 2;
            return source_packet;
        endfunction

        task body();
            int offered_frames = 1;
            current_policy = defaults();
            drive(0, 0, 1, '0);
            repeat (2)
                drive(0, 0, 0, '0);
            drive(1, 0, 0, '0);
            drive(1, 1, 0, '1);
            sending[0] = frame(129, workload_name == "abort_overlap" ? 8 : 0, 32'h31284305);
            for (int edge_index = 0; edge_index < 256; edge_index++) begin
                if (sending[0] == null && offered_frames == 1) begin
                    sending[0] = frame(64, -1, 32'h684d29ab);
                    offered_frames++;
                end
                cycle(edge_index, 0);
                if (offered_frames == 2 && sending[0] == null && idle_seen) begin
                    drive(1, 0, 0, '1);
                    return;
                end
            end
            `uvm_fatal("ABORT_WITNESS_DRAIN", "Abort and its successor did not drain")
        endtask
    endclass

    class ingress_rejected_drain_overlap extends ingress_abort_overlap;
        function new(string name = "rejected_drain_overlap");
            super.new(name);
        endfunction

        task body();
            bit reject_started;
            current_policy = defaults();
            drive(0, 0, 1, '0);
            repeat (2)
                drive(0, 0, 0, '0);
            drive(1, 0, 0, '0);
            drive(1, 1, 0, '1);
            sending[0] = frame(60, -1, 32'hb1752b01);
            sending[1] = frame(60, -1, 32'hb152b730);
            for (int edge_index = 0; edge_index < 256; edge_index++) begin
                if (sending[1] == null && !reject_started) begin
                    sending[1] = frame(60, workload_name == "rejected_drain_neighbor" ? 0 : 2,
                                       32'h282fd169);
                    sending[1].header.destination = 8'hff;
                    reject_started = 1;
                end
                cycle(edge_index, 0);
                if (reject_started && sending[0] == null && sending[1] == null && idle_seen) begin
                    drive(1, 0, 0, '1);
                    return;
                end
            end
            `uvm_fatal("REJECTED_DRAIN_WITNESS", "Concurrent old write and rejected frame did not drain")
        endtask
    endclass
