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

    function automatic ingress_targeted_workload targeted_ingress(string name);
        case (name)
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
