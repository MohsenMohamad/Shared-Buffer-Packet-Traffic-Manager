    class ingress_responder_equivalence_test extends uvm_test;
        `uvm_component_utils(ingress_responder_equivalence_test)

        typedef virtual ingress_responder_if #(pool_request_t, pool_response_t) pool_if_t;
        typedef virtual ingress_responder_if #(payload_request_t, payload_response_t) payload_if_t;
        responder_config #(pool_request_t, pool_response_t) pool_cfg[2];
        responder_config #(payload_request_t, payload_response_t) payload_cfg[2];
        responder_agent #(pool_request_t, pool_response_t) pool_agents[2];
        responder_agent #(payload_request_t, payload_response_t) payload_agents[2];
        responder_capture #(pool_request_t, pool_response_t) pool_traces[2];
        responder_capture #(payload_request_t, payload_response_t) payload_traces[2];
        localparam logic [511:0] WORD_A = {16{32'h04030201}};
        localparam logic [511:0] WORD_B = {16{32'h60f25ad3}};
        localparam logic [511:0] WORD_C = {16{32'h70204321}};
        int profile, latency, ports, cells, descriptors;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            pool_pin_responder pool_model;
            payload_pin_responder payload_model;
            super.build_phase(phase);
            if (!$value$plusargs("profile=%d", profile) || !(profile inside {PRIMARY, SMALL}) ||
                !$value$plusargs("latency=%d", latency) || !(latency inside {1, 2}))
                $fatal(1, "Select responder profile and RAM latency");
            ports = profile == SMALL ? 2 : 4;
            cells = profile == SMALL ? 16 : 1024;
            descriptors = profile == SMALL ? 8 : 256;
            for (int i = 0; i < 2; i++) begin
                pool_cfg[i] = new;
                payload_cfg[i] = new;
                if (!uvm_config_db #(pool_if_t)::get(this, "", $sformatf("pool%0d",i), pool_cfg[i].signals) ||
                    !uvm_config_db #(payload_if_t)::get(this, "", $sformatf("payload%0d",i), payload_cfg[i].signals))
                    $fatal(1, "Missing typed responder interfaces");
                pool_cfg[i].mode = i == 0 ? UVM_ACTIVE : UVM_PASSIVE;
                payload_cfg[i].mode = pool_cfg[i].mode;
                pool_agents[i] = new($sformatf("pool%0d", i), this);
                payload_agents[i] = new($sformatf("payload%0d", i), this);
                pool_agents[i].cfg = pool_cfg[i];
                payload_agents[i].cfg = payload_cfg[i];
                pool_traces[i] = new($sformatf("pool_trace%0d", i), this);
                payload_traces[i] = new($sformatf("payload_trace%0d", i), this);
            end
            pool_model = new(profile);
            payload_model = new(latency);
            pool_cfg[0].model = pool_model;
            payload_cfg[0].model = payload_model;
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            for (int i = 0; i < 2; i++) begin
                pool_agents[i].monitor.samples.connect(pool_traces[i].analysis_export);
                payload_agents[i].monitor.samples.connect(payload_traces[i].analysis_export);
            end
        endfunction

        task sample_pool(bit rst_n, pool_request_t request, pool_response_t external_response);
            for (int side = 0; side < 2; side++) begin
                pool_cfg[side].signals.rst_n = rst_n;
                pool_cfg[side].signals.request = request;
                pool_cfg[side].signals.external_response = external_response;
                pool_cfg[side].signals.prepare_id++;
            end
            #2ns;
            for (int side = 0; side < 2; side++)
                pool_cfg[side].signals.clk = 1;
            #2ns;
            for (int side = 0; side < 2; side++)
                pool_cfg[side].signals.clk = 0;
        endtask

        task exhaust_old_ranks();
            pool_request_t request;
            pool_response_t external_response;
            for (int installed = 0; installed < descriptors; installed++) begin
                request = '0;
                request.initialized = 1;
                request.reserves[0] = '{1, 0, 1, descriptors-installed-1};
                external_response = '0;
                external_response.old_pool.physical_free = cells-installed;
                external_response.old_pool.unreserved = cells-installed;
                external_response.old_pool.free_desc = descriptors-installed;
                external_response.old_pool.held[0] = 11'(installed);
                for (int rank = 0; rank < ports && rank < descriptors-installed; rank++) begin
                    external_response.rank_valid[rank] = 1;
                    external_response.rank_id[rank] = 8'(descriptors-installed-rank-1);
                end
                sample_pool(1, request, external_response);
                request.reserves = '0;
                external_response.old_pool.unreserved--;
                external_response.old_pool.free_desc--;
                external_response.old_pool.held[0]++;
                external_response.old_pool.reserved_free = 1;
                external_response.rank_valid = '0;
                external_response.rank_id = '0;
                for (int rank = 0; rank < ports && rank < descriptors-installed-1; rank++) begin
                    external_response.rank_valid[rank] = 1;
                    external_response.rank_id[rank] = 8'(descriptors-installed-rank-2);
                end
                repeat (7)
                    sample_pool(1, request, external_response);
                request.write_offer = 1;
                external_response.write_accept = 1;
                external_response.write_id = cells-installed-1;
                sample_pool(1, request, external_response);
            end
            request = '0;
            request.initialized = 1;
            request.releases[0] = '{1, 1, 1, cells-1, descriptors-1, 0, 0};
            external_response = '0;
            external_response.old_pool.physical_free = cells-descriptors;
            external_response.old_pool.unreserved = cells-descriptors;
            external_response.old_pool.held[0] = 11'(descriptors);
            sample_pool(1, request, external_response);
            request.releases = '0;
            external_response.old_pool.physical_free++;
            external_response.old_pool.unreserved++;
            external_response.old_pool.free_desc = 1;
            external_response.old_pool.held[0]--;
            external_response.rank_valid[0] = 1;
            external_response.rank_id[0] = 8'(descriptors-1);
            sample_pool(1, request, external_response);
        endtask

        task run_pool();
            pool_request_t request;
            pool_response_t observed_external;
            pool_t old_pool;
            int next_rank;
            for (int tick = 0; tick < 10; tick++) begin
                request = '0;
                request.initialized = tick inside {[1:7]};
                observed_external = '0;
                if (tick == 1 || tick == 9) begin
                    old_pool = '0;
                    old_pool.physical_free = cells;
                    old_pool.unreserved = cells;
                    old_pool.free_desc = descriptors;
                    next_rank = descriptors - 1;
                end
                if (tick == 9)
                    request.initialized = 1;
                if (request.initialized) begin
                    observed_external.old_pool = old_pool;
                    for (int r = 0; r < ports; r++) begin
                        // This hand-derived history never reaches a gap among
                        // the advertised ranks. The return in tick 6 is behind
                        // the current scan origin and increases next-edge D.
                        observed_external.rank_valid[r] = 1;
                        observed_external.rank_id[r] = 8'(next_rank-r);
                    end
                end
                case (tick)
                    2: begin
                        request.reserves[0] = '{1, 0, 1, descriptors-1};
                        request.reserves[1] = '{1, 1, 2, descriptors-2};
                        next_rank -= 2;
                        old_pool.free_desc -= 2;
                        old_pool.unreserved -= 3;
                        old_pool.reserved_free = 3;
                        old_pool.held[0] = 1;
                        old_pool.held[1] = 2;
                    end
                    3, 4, 6: begin
                        request.write_offer = 1;
                        observed_external.write_accept = 1;
                        observed_external.write_id = cells - (tick == 3 ? 1 : tick == 4 ? 2 : 3);
                        old_pool.physical_free--;
                        old_pool.reserved_free--;
                        if (tick == 6) begin
                            request.reserves[0] = '{1, 2, 1, descriptors-3};
                            request.releases[0] = '{1, 1, 1, cells-1, descriptors-1, 0, 0};
                            next_rank--;
                            old_pool.physical_free++;
                            old_pool.held[0] = 0;
                            old_pool.held[2] = 1;
                            old_pool.reserved_free++;
                        end
                    end
                    default: begin end
                endcase
                sample_pool(tick != 0 && tick != 8, request, observed_external);
            end
            exhaust_old_ranks();
        endtask

        task run_payload();
            payload_request_t request;
            payload_response_t observed_external;
            for (int tick = 0; tick <= 14; tick++) begin
                request = '0;
                observed_external = '0;
                if (tick >= 5+latency)
                    observed_external.read_data = WORD_A;
                if (tick >= 7+latency)
                    observed_external.read_data = WORD_B;
                if (tick >= 10+latency)
                    observed_external.read_data = WORD_C;
                case (tick)
                    1: request.write_cmd = '{1, 13, WORD_A};
                    2: begin
                        request.write_cmd = '{1, 4, WORD_C};
                        request.link_append = '{1, 13, 4};
                    end
                    3: request.write_cmd = '{1, 10, WORD_B};
                    4: begin
                        request.write_cmd = '{1, 2, WORD_A};
                        request.link_append = '{1, 10, 2};
                    end
                    5: begin
                        request.read_enable = 1;
                        request.read_address = 13;
                        request.tx_enable = 1;
                        request.tx_address = 13;
                        request.abort_enable = 1;
                        request.abort_address = 10;
                        observed_external.tx_lookup = '{1, 13, 4};
                        observed_external.abort_lookup = '{1, 10, 2};
                    end
                    7: begin
                        request.read_enable = 1;
                        request.read_address = 10;
                    end
                    10: begin
                        request.read_enable = 1;
                        request.read_address = 4;
                        request.tx_enable = 1;
                        request.tx_address = 13;
                        observed_external.tx_lookup = '{1, 13, 4};
                    end
                    default: begin end
                endcase
                for (int i = 0; i < 2; i++) begin
                    payload_cfg[i].signals.rst_n = tick != 0 && tick != 8 && tick != 9;
                    payload_cfg[i].signals.request = request;
                    payload_cfg[i].signals.external_response = observed_external;
                    payload_cfg[i].signals.prepare_id++;
                end
                #3ns;
                for (int i = 0; i < 2; i++)
                    payload_cfg[i].signals.clk = 1;
                #3ns;
                for (int i = 0; i < 2; i++)
                    payload_cfg[i].signals.clk = 0;
            end
        endtask

        task run_phase(uvm_phase phase);
            int pool_edges = 10 + 9*descriptors + 2;
            phase.raise_objection(this);
            if (pool_agents[1].driver != null || payload_agents[1].driver != null)
                $fatal(1, "Passive caller instantiated a driver");
            pool_cfg[1].signals.external_responder = 1;
            payload_cfg[1].signals.external_responder = 1;
            #1ns;
            fork
                run_pool();
                run_payload();
            join
            for (int i = 0; i < 2; i++)
                if (pool_traces[i].rows.size() != pool_edges || payload_traces[i].rows.size() != 15)
                    $fatal(1, "Incomplete typed responder trace");
            foreach (pool_traces[0].rows[i]) begin
                if (pool_traces[0].rows[i] != pool_traces[1].rows[i])
                    $fatal(1, "Pool active/passive pins differ on edge %0d", i);
                if (i < 10 || i >= pool_edges-2)
                    $display("TM18_POOL_AGENT_SAMPLE %h", pool_traces[0].rows[i]);
            end
            foreach (payload_traces[0].rows[i]) begin
                if (payload_traces[0].rows[i] != payload_traces[1].rows[i])
                    $fatal(1, "Payload active/passive pins differ on edge %0d", i);
                $display("TM18_PAYLOAD_AGENT_SAMPLE %h", payload_traces[0].rows[i]);
            end
            $display("TM18_RESPONDER_EQUIVALENCE_PASS profile=%0d latency=%0d pool=%0d payload=15",
                     profile, latency, pool_edges);
            phase.drop_objection(this);
        endtask
    endclass
