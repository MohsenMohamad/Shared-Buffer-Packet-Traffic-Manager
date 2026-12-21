    class ingress_production_workload extends ingress_workload;
        function new(string name = "production_traffic");
            super.new(name);
        endfunction

        task body();
            int next_reset;
            bit pending_source;
            restart();
            if (workload_name == "reset_reuse")
                next_reset = 128 + $urandom_range(383);
            for (int edge_number = 0; edge_number < active_budget; edge_number++) begin
                if (workload_name == "reset_reuse" && edge_number == next_reset) begin
                    restart();
                    next_reset += 128 + $urandom_range(1919);
                end
                cycle(edge_number, 1);
            end
            for (int drain_edge = 0; drain_edge < 65536; drain_edge++) begin
                cycle(drain_edge, 0);
                pending_source = 0;
                for (int p = 0; p < ports; p++)
                    pending_source |= sending[p] != null || offers[p].valid;
                if (idle_seen && !pending_source) begin
                    drive(1, 0, 0, '1);
                    return;
                end
            end
            `uvm_fatal("PRODUCTION_DRAIN", "Continuous ingress traffic did not drain")
        endtask
    endclass

    class ingress_status_metadata_reuse extends ingress_targeted_workload;
        function new(string name = "ingress_status_metadata_reuse");
            super.new(name);
        endfunction

        task body();
            ingress_ecn_plan good = new;
            good.tag_seed = 16'h4bef;
            good.payload_seed = 32'hc0d364a5;
            begin_targets();
            sample_edge('1);

            // Write both polarities in every physical status slot. Rejected
            // headers must retain their raw fields in the ordered disposition.
            for (int pass = 0; pass < 3; pass++) begin
                for (int slot = 0; slot < RX_DISPOSITION_DEPTH; slot++) begin
                    for (int lane = 0; lane < ports; lane++) begin
                        offers[lane].valid = 1;
                        offers[lane].beat = '{64'd0, 8'hff, 1'b1};
                        offers[lane].metadata = pass == 1 ? '1 : '0;
                    end
                    sample_edge('1);
                end
            end
            for (int beat = 0; beat < 8; beat++) begin
                for (int lane = 0; lane < ports; lane++)
                    offers[lane] = wire_word(60, beat, good, lane, 0, lane * CLASS_COUNT);
                sample_edge('1);
            end
            offers = '0;
            stop_when_drained(96);
        endtask
    endclass

    function automatic ingress_targeted_workload targeted_ingress(string name);
        case (name)
            "status_metadata_reuse": begin
                ingress_status_metadata_reuse seq = new;
                return seq;
            end
            "targeted_ecn_directed", "targeted_ecn_random": begin
                ingress_ecn_sequence seq = new;
                return seq;
            end
            "targeted_dynamic_directed", "targeted_dynamic_random": begin
                ingress_dynamic_sequence seq = new;
                return seq;
            end
            "targeted_admission_directed", "targeted_admission_random": begin
                ingress_admission_sequence seq = new;
                return seq;
            end
            "targeted_prefix_directed", "targeted_prefix_random",
            "targeted_primary_prefix_directed", "targeted_primary_prefix_random": begin
                ingress_prefix_sequence seq = new;
                return seq;
            end
            "targeted_reset_directed", "targeted_reset_random": begin
                ingress_reset_sequence seq = new;
                return seq;
            end
            "targeted_overlap_directed", "targeted_overlap_random": begin
                ingress_overlap_sequence seq = new;
                return seq;
            end
            default: return null;
        endcase
    endfunction
