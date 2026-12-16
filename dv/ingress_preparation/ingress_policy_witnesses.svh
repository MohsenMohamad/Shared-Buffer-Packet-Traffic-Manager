class ingress_policy_witnesses;
    static function void expect_reason(verdict_t verdict, disposition_code_t reason,
                                       bit permanent, string witness);
        if (verdict.granted || verdict.reason != reason || verdict.permanent != permanent)
            `uvm_fatal("POLICY_WITNESS", witness)
    endfunction

    static function void run(int profile);
        int unsigned n_tx, n_q, capacity, limit_bytes;
        ingress_metadata_t header;
        ingress_raw_pkg::policy_t policy;
        pool_t prefix;
        verdict_t result;

        n_tx = profile == SMALL ? 2 : 4;
        n_q = n_tx * 4;
        capacity = profile == SMALL ? 16 : 1024;
        limit_bytes = profile == SMALL ? 192 : 1536;
        header = '0;
        policy = '0;
        prefix = '0;
        prefix.unreserved = capacity;
        prefix.free_desc = 1;
        policy.limit[n_q - 1] = 11'(capacity);
        header.destination = 8'(n_tx - 1);
        header.traffic_class = 8'd3;
        // Group the expected demand by cell span instead of using the
        // oracle's round-up formula for each input.
        for (int n = 1; n <= limit_bytes / 64; n++) begin
            int first_length;
            first_length = n == 1 ? 60 : 64 * (n - 1) + 1;
            for (int bytes = first_length; bytes <= 64 * n; bytes++) begin
                header.length = 16'(bytes);
                result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                                       n_tx, capacity, limit_bytes);
                if (!result.granted || result.demand != n || result.qid != n_q - 1)
                    `uvm_fatal("POLICY_LENGTH", $sformatf("Legal length %0d demand %0d", bytes, n))
            end
        end
        header.length = 16'(limit_bytes + 1);
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_LENGTH, 0, "first oversized length");
        header.length = 65535;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_LENGTH, 0, "raw length 65535");
        header.destination = 8'(n_tx);
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_ROUTE, 0, "first invalid destination precedes invalid length");
        header.destination = 255;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_ROUTE, 0, "raw destination 255");
        header.destination = 0;
        header.traffic_class = 4;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_ROUTE, 0, "first invalid class");
        header.traffic_class = 255;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_ROUTE, 0, "raw class 255");
        header.traffic_class = 0;
        header.length = 0;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_LENGTH, 0, "raw length zero");
        header.length = 59;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, BAD_LENGTH, 0, "last undersized length");

        header.length = 65;
        policy.limit[0] = 1;
        prefix.free_desc = 0;
        prefix.unreserved = 0;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, QUEUE_LIMIT, 1, "permanent limit ahead of both shortages");
        policy.limit[0] = 2;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, NO_DESCRIPTOR, 0, "descriptor ahead of cell shortage");
        prefix.free_desc = 1;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, NO_CELLS, 0, "cell shortage");
        prefix.unreserved = 2;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        if (!result.granted)
            `uvm_fatal("POLICY_WITNESS", "Static limit equals demand")
        policy.limit[0] = 3;
        prefix.held[0] = 2;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, QUEUE_LIMIT, 0, "temporary static limit after sufficient resources");
        prefix.held[0] = 1;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        if (!result.granted)
            `uvm_fatal("POLICY_WITNESS", "Static limit above demand")

        policy.dynamic_policy = 1;
        policy.alpha[0] = 64;
        prefix.held[0] = 0;
        prefix.held[1] = 11'(capacity - 10);
        prefix.unreserved = 10;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        if (!result.granted)
            `uvm_fatal("POLICY_WITNESS", "Dynamic U=10, floor=2")
        prefix.held[1]++;
        prefix.unreserved = 9;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, QUEUE_LIMIT, 0, "dynamic U=9, floor=1");
        policy.alpha[0] = 0;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, QUEUE_LIMIT, 1, "zero alpha and no protected minimum");

        policy.minimum[0] = 2;
        policy.alpha[0] = 31;
        prefix.held[0] = 1;
        prefix.held[1] = 11'(capacity - 11);
        prefix.unreserved = 10;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, QUEUE_LIMIT, 0, "minimum crossing floors 248/256 to zero");
        policy.alpha[0] = 32;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        if (!result.granted)
            `uvm_fatal("POLICY_WITNESS", "Minimum crossing floors 256/256 to one")
        policy.minimum[1] = 11'(capacity - 2);
        prefix.held[0] = 2;
        prefix.held[1] = 0;
        prefix.unreserved = capacity - 2;
        policy.alpha[0] = 4096;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        expect_reason(result, QUEUE_LIMIT, 0, "fully protected pool with exhausted target minimum");
        prefix.held[0] = 0;
        prefix.unreserved = capacity;
        result = ingress_policy_pkg::ingress_policy::evaluate(header, policy, prefix,
                                                               n_tx, capacity, limit_bytes);
        if (!result.granted)
            `uvm_fatal("POLICY_WITNESS", "No shared remainder is required for x=0")
        `uvm_info("TM18_POLICY", $sformatf("Checked %0d legal lengths and policy witnesses",
                  limit_bytes - 59), UVM_NONE)
    endfunction
endclass
