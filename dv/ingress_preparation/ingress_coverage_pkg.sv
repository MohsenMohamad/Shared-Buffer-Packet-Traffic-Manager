package ingress_coverage_pkg;
    import tm_multi_fixed::*;
    import ingress_raw_pkg::*;

    typedef bit [2:0] categories_t;
    localparam categories_t DIRECTED = 3'b001;
    localparam categories_t RANDOM = 3'b010;
    localparam categories_t COMBINED = 3'b100;

    typedef enum int {
        GRANT, ROUTE, LENGTH, PERMANENT, DESC_SHORT, CELL_SHORT, TEMPORARY
    } outcome_t;
    typedef enum int {PROTECTED, AT_LIMIT, CROSSING, FROM_LIMIT, ABOVE_LIMIT} shape_t;
    typedef enum int {FIRST, INTERIOR, BOUNDARY, FINAL_FULL, FINAL_PARTIAL} phase_t;
    typedef enum int {
        RESET_CAPTURE, RESET_FULL_CAPTURE, RESET_PARTIAL, RESET_STAGE,
        RESET_PUBLICATION, RESET_STATUS, RESET_DRAIN, RESET_CLEANUP, RESET_RETURN,
        RESET_CAPTURE_CLEANUP, RESET_STAGE_STATUS, RESET_PUBLICATION_RETURN,
        RESET_PARTIAL_ONLY, RESET_COMPLETED_ONLY, RESET_PARTIAL_AND_COMPLETED,
        RESET_MULTI_INGRESS
    } reset_bin_t;

    localparam int RESET_PHASE_COUNT = RESET_MULTI_INGRESS + 1;
    typedef bit [RESET_PHASE_COUNT-1:0] reset_phases_t;

    function automatic reset_phases_t reset_phases(state_t settled,
                                                  bit [PORTS-1:0] partial_lanes,
                                                  bit prior_return, int lanes);
        reset_phases_t phases;
        int pending_ingresses;
        phases[RESET_CAPTURE] = |settled.capture_depth;
        phases[RESET_PUBLICATION] = settled.publication_pending;
        phases[RESET_STATUS] = |settled.status_depth;
        phases[RESET_DRAIN] = |settled.draining;
        phases[RESET_CLEANUP] = |settled.cleanup_pending;
        phases[RESET_RETURN] = prior_return;
        phases[RESET_PARTIAL] = |partial_lanes;
        for (int p = 0; p < lanes; p++) begin
            int partial_slot;
            partial_slot = int'(partial_lanes[p]);
            if (int'(settled.stage_depth[p]) < partial_slot)
                $fatal(1, "Partial assembly has no occupied staging slot on ingress %0d", p);
            phases[RESET_STAGE] |= int'(settled.stage_depth[p]) > partial_slot;
            phases[RESET_FULL_CAPTURE] |= settled.capture_depth[p] == 2;
            pending_ingresses += int'(settled.capture_depth[p] != 0 || settled.stage_depth[p] != 0 ||
                                      settled.status_depth[p] != 0 || settled.draining[p] ||
                                      settled.cleanup_pending[p]);
        end
        phases[RESET_PARTIAL_ONLY] = phases[RESET_PARTIAL] && !phases[RESET_STAGE];
        phases[RESET_COMPLETED_ONLY] = phases[RESET_STAGE] && !phases[RESET_PARTIAL];
        phases[RESET_PARTIAL_AND_COMPLETED] = phases[RESET_STAGE] && phases[RESET_PARTIAL];
        phases[RESET_MULTI_INGRESS] = pending_ingresses > 1;
        phases[RESET_CAPTURE_CLEANUP] = phases[RESET_CAPTURE] && phases[RESET_CLEANUP];
        phases[RESET_STAGE_STATUS] = phases[RESET_STAGE] && phases[RESET_STATUS];
        phases[RESET_PUBLICATION_RETURN] = phases[RESET_PUBLICATION] && phases[RESET_RETURN];
        return phases;
    endfunction

    function automatic bit reset_interrupted_drain(bit pending, bit draining);
        return pending && draining;
    endfunction

    localparam string ADM = "ADM-PREFIX";
    localparam string DYN = "DYN-SHARED";
    localparam string CAP = "CAP-STAGE-STATUS";
    localparam string FMT = "FMT-LIFETIME";
    localparam string WRITE_RETURN = "WRITE-PUBLISH-RETURN";
    localparam string ECN = "ECN-CREDIT";
    localparam string EPOCH = "RESET-PHASE";

    // Identities use positional integer fields so the acceptance and sampler
    // share names without sharing fixture or oracle computations.
    function automatic string key(string label, int a = -1, int b = -1,
                                  int c = -1, int d = -1, int e = -1, int f = -1);
        int fields[6] = '{a, b, c, d, e, f};
        string name = label;
        foreach (fields[i])
            if (fields[i] != -1)
                name = {name, $sformatf("/%0d", fields[i])};
        return name;
    endfunction

    function automatic int alpha_class(int alpha);
        case (alpha)
            0: return 0;
            1: return 1;
            64: return 2;
            255: return 3;
            256: return 4;
            257: return 5;
            4096: return 6;
            default: return 7;
        endcase
    endfunction

    function automatic int compare(int value, int bound_value);
        return value < bound_value ? 0 : value == bound_value ? 1 : 2;
    endfunction

    class ingress_coverage_registry;
        int profile, ports, cells;
        categories_t required[string];
        string families[string];
        bit directed[string], random_hits[string];

        function new(int selected_profile);
            if (!(selected_profile inside {PRIMARY, SMALL}))
                $fatal(1, "Unknown component coverage profile %0d", selected_profile);
            profile = selected_profile;
            ports = profile == SMALL ? 2 : 4;
            cells = profile == SMALL ? 16 : 1024;
            register_admission();
            register_dynamic();
            register_capacity();
            register_format();
            register_write_return();
            register_ecn();
            register_reset();
            register_existing();
        endfunction

        function void add(string family, string identity, categories_t needed);
            string full_id = {family, "/", identity};
            if (required.exists(full_id))
                $fatal(1, "Duplicate coverage identity %s", full_id);
            required[full_id] = needed;
            families[full_id] = family;
        endfunction

        function void observe(bit randomized, string family, string identity);
            string full_id = {family, "/", identity};
            if (randomized)
                random_hits[full_id] = 1;
            else
                directed[full_id] = 1;
        endfunction

        function void register_existing();
            string d[$], r[$];
            d = '{"capture 0,1,0,1", "capture 1,1,1,1", "capture 1,0,1,1",
                  "admission 1,1,2,0,0", "admission 0,1,1,0,0",
                  "cleanup 0,0,1,1", "cleanup 0,1,1,1", "resource_overlap 1,0,0,0",
                  "resource_overlap 0,1,0,0", "resource_overlap 0,0,1,0",
                  "capture 2,1,1,1", "capture 2,0,1,0"};
            r = '{"capture 2,1,1,1", "admission 5,1,0,1,0", "admission 0,1,1,0,0"};
            if (profile == PRIMARY) begin
                d.push_back("status_completion 8,2,0,0");
                d.push_back("status 8,1,1,0");
            end
            foreach (d[i])
                add("BASELINE", d[i], DIRECTED);
            foreach (r[i]) begin
                if (required.exists({"BASELINE/", r[i]}))
                    required[{"BASELINE/", r[i]}] |= RANDOM;
                else
                    add("BASELINE", r[i], RANDOM);
            end
            add("BASELINE", "reset_reuse identity_changed_bytes", COMBINED);
        endfunction

        function void register_admission();
            for (int j = 0; j < ports; j++)
                for (int rank = 0; rank <= j; rank++)
                    for (int result = GRANT; result <= TEMPORARY; result++)
                        for (int returns = 0; returns < 4; returns++) begin
                            categories_t needed = COMBINED;
                            if (returns == 2 && j == ports - 1)
                                continue;
                            if (j == 0 && returns == 0)
                                needed |= DIRECTED;
                            if ((result inside {GRANT, DESC_SHORT, CELL_SHORT}) &&
                                (rank == j || returns != 0))
                                needed |= RANDOM;
                            add(ADM, key("reason", j, rank, result, returns), needed);
                        end
            for (int cursor = 0; cursor < ports; cursor++) begin
                add(ADM, key("empty_scan", cursor), DIRECTED | COMBINED);
                for (int j = 0; j < ports; j++)
                    for (int offset = j; offset < ports; offset++)
                        for (int first_rejected = 0; first_rejected < 2; first_rejected++)
                            add(ADM, key("cursor", cursor, j, offset, first_rejected),
                                COMBINED | (j == 0 ? DIRECTED : RANDOM));
            end
            for (int j = 1; j < ports; j++)
                for (int relationship = 0; relationship < (j == 1 ? 3 : 4); relationship++)
                    for (int result = GRANT; result <= TEMPORARY; result++)
                        if (!(result inside {ROUTE, LENGTH}))
                            add(ADM, key("queue", j, relationship, result), COMBINED);
            // Changes in the availability of the current request, not the
            // availability of a previous (possibly differently sized) grant.
            for (int has_old = 0; has_old < 2; has_old++)
                for (int has_prefix = 0; has_prefix <= has_old; has_prefix++)
                    for (int same_return = 0; same_return < 2; same_return++) begin
                        add(ADM, key("descriptor_supply", has_old, has_prefix, same_return),
                            DIRECTED | COMBINED);
                        add(ADM, key("cell_supply", has_old, has_prefix, same_return),
                            DIRECTED | COMBINED);
                    end
            for (int result = GRANT; result <= TEMPORARY; result++) begin
                if (result inside {ROUTE, LENGTH})
                    continue;
                if (result != PERMANENT && result != TEMPORARY)
                    add(ADM, key("static_limit", result, 0), DIRECTED | COMBINED);
                if (result != PERMANENT && result != TEMPORARY)
                    add(ADM, key("static_limit", result, 1), DIRECTED | COMBINED);
                if (result != GRANT)
                    add(ADM, key("static_limit", result, 2), DIRECTED | COMBINED);
            end
            add(ADM, "last_old_descriptor", DIRECTED | COMBINED);
            add(ADM, "last_old_credit", DIRECTED | COMBINED);
        endfunction

        function void register_dynamic();
            bit possible[8][2][3];
            // For positive S, Enew ranges over [1,C-S]. Determine whether
            // each comparison is arithmetically possible from its endpoints.
            for (int a = 0; a <= 4096; a++)
                for (int shared_after = 1; shared_after < cells; shared_after++) begin
                    int class_id = alpha_class(a);
                    int product = a * shared_after;
                    int threshold = product / 256;
                    int largest = cells - shared_after;
                    int fraction = int'(product % 256 != 0);
                    if (threshold > 1)
                        possible[class_id][fraction][0] = 1;
                    if (threshold >= 1 && threshold <= largest)
                        possible[class_id][fraction][1] = 1;
                    if (threshold < largest)
                        possible[class_id][fraction][2] = 1;
                end
            foreach (possible[a, frac, relation])
                if (possible[a][frac][relation])
                    add(DYN, key("rounding", a, frac, relation),
                        COMBINED | (a == 7 ? categories_t'(0) : DIRECTED | RANDOM));

            for (int minimum_sum = 0; minimum_sum < 3; minimum_sum++)
                for (int shape = PROTECTED; shape <= ABOVE_LIMIT; shape++) begin
                    if (minimum_sum == 0 && shape < FROM_LIMIT)
                        continue;
                    if (minimum_sum == 2 && shape == ABOVE_LIMIT)
                        continue;
                    if (shape inside {PROTECTED, AT_LIMIT}) begin
                        add(DYN, key("shape", minimum_sum, shape, 3, 3),
                            DIRECTED | COMBINED);
                    end else begin
                        if (minimum_sum != 0)
                            add(DYN, key("shape", minimum_sum, shape, 0, 2),
                                DIRECTED | COMBINED);
                        if (minimum_sum != 2) begin
                            add(DYN, key("shape", minimum_sum, shape, 1, 2),
                                DIRECTED | COMBINED);
                            for (int relation = 0; relation < 3; relation++)
                                add(DYN, key("shape", minimum_sum, shape, 2, relation),
                                    COMBINED | (shape == CROSSING ? DIRECTED | RANDOM : categories_t'(0)));
                        end
                    end
                end
            for (int prefix_kind = 0; prefix_kind < 3; prefix_kind++)
                for (int relation = 0; relation < 3; relation++)
                    add(DYN, key("prefix_compare", prefix_kind, relation), COMBINED);
            if (profile == PRIMARY)
                add(DYN, "product_over_16_bits", DIRECTED | COMBINED);
        endfunction

        function void register_capacity();
            for (int depth = 0; depth <= 2; depth++)
                for (int pop = 0; pop <= int'(depth != 0); pop++)
                    for (int ready = 0; ready < 2; ready++)
                        for (int offered_valid = 0; offered_valid < 2; offered_valid++) begin
                            categories_t needed = COMBINED;
                            if ((depth < 2 && ready == 0) || (depth == 2 && ready != 0 && pop == 0))
                                continue;
                            if (offered_valid != 0 && pop != 0)
                                needed |= DIRECTED;
                            if (depth == 2 && pop != 0 && ready != 0 && offered_valid != 0)
                                needed |= RANDOM;
                            add(CAP, key("capture", depth, pop, ready, offered_valid), needed);
                        end
            add(CAP, "capture_hold_release", DIRECTED | RANDOM | COMBINED);
            add(CAP, "capture_hold_reset", DIRECTED | COMBINED);
            for (int depth = 0; depth <= (profile == SMALL ? 2 : 3); depth++) begin
                add(CAP, key("live_stage", depth), COMBINED);
                if (depth != 0)
                    add(CAP, key("old_stage_write", depth), COMBINED);
            end
            for (int alternative = 0; alternative < 7; alternative++)
                add(CAP, key("structural_stage", alternative), DIRECTED);
            for (int depth = 0; depth <= (profile == SMALL ? 5 : 8); depth++) begin
                add(CAP, key("status_depth", depth), COMBINED);
                if (depth != 0)
                    add(CAP, key("status_pop", depth), COMBINED);
                if (depth < 8)
                    add(CAP, key("status_insert", depth), COMBINED);
            end
            add(CAP, key("status_merge", 1, 0, 0), COMBINED);
            add(CAP, key("status_merge", 1, 1, 0), COMBINED);
            add(CAP, key("status_merge", 1, 0, 1), COMBINED);
            add(CAP, key("status_merge", 2, 0, 0), COMBINED);
            add(CAP, "stage_registered_close", DIRECTED | COMBINED);
            add(CAP, "status_head_wrap", DIRECTED | RANDOM | COMBINED);
            add(CAP, "status_tail_wrap", DIRECTED | RANDOM | COMBINED);
            add(CAP, "younger_ready_behind_old", DIRECTED | COMBINED);
            add(CAP, "status_full_exchange", DIRECTED);
            add(CAP, "status_full_hold", DIRECTED);
        endfunction

        function void register_format();
            for (int phase = FIRST; phase <= FINAL_PARTIAL; phase++) begin
                for (int error_class = 1; error_class < 8; error_class++) begin
                    bit final_phase = phase inside {FINAL_FULL, FINAL_PARTIAL};
                    if ((error_class & 6) == 6 ||
                        (final_phase && ((error_class & 2) != 0)) ||
                        (!final_phase && ((error_class & 4) != 0)))
                        continue;
                    add(FMT, key("framing", phase, error_class),
                        DIRECTED | COMBINED | (error_class == 1 ? RANDOM : categories_t'(0)));
                end
                for (int assigned = 0; assigned < (phase == FIRST ? 1 : 3); assigned++)
                    for (int order = 0; order < 4; order++)
                        add(FMT, key("drain_order", phase, assigned, order),
                            COMBINED | (phase == FIRST || assigned == 2 ? DIRECTED : categories_t'(0)));
            end
            for (int old_written = 0; old_written < 3; old_written++)
                for (int staged = 0; staged < 2; staged++)
                    for (int partial = 0; partial < 2; partial++)
                        for (int choice = 0; choice < (staged == 0 ? 1 : 3); choice++) begin
                            if (profile == SMALL && staged != 0 &&
                                (old_written == 2 || (partial != 0 && choice == 0)))
                                continue;
                            add(FMT, key("material", old_written, staged, partial, choice),
                                COMBINED | (choice != 0 ? DIRECTED : categories_t'(0)));
                        end
            for (int assigned = 0; assigned < 3; assigned++) begin
                add(FMT, key("finish", assigned, 0), DIRECTED | COMBINED);
                add(FMT, key("finish", assigned, 1), DIRECTED | COMBINED);
                add(FMT, key("reuse", assigned), COMBINED);
            end
            add(FMT, "maximum_length_abort", DIRECTED | RANDOM | COMBINED);
            add(FMT, "preserve_unrelated_write", DIRECTED | COMBINED);
            add(FMT, "ordered_lookup_reclaim", DIRECTED | RANDOM | COMBINED);
            add(FMT, "reclaim_during_drain", RANDOM | COMBINED);
            add(FMT, "reset_after_terminated_drain", DIRECTED | COMBINED);
        endfunction

        function void register_write_return();
            for (int write_present = 0; write_present < 2; write_present++)
                for (int publication_present = 0; publication_present < 2; publication_present++)
                    for (int count = 0; count <= ports + 1; count++)
                        for (int cleanup_has_cell = 0; cleanup_has_cell < 2; cleanup_has_cell++) begin
                            if ((write_present + publication_present + count == 0) ||
                                count < cleanup_has_cell || count - cleanup_has_cell > ports ||
                                (profile == SMALL && write_present != 0 &&
                                 publication_present != 0 && cleanup_has_cell != 0))
                                continue;
                            add(WRITE_RETURN, key("overlap", write_present, publication_present,
                                                  count, cleanup_has_cell),
                                COMBINED | (count == ports + 1 ? DIRECTED : categories_t'(0)) |
                                (write_present != 0 && publication_present != 0 ? RANDOM : categories_t'(0)));
                        end
            for (int is_final = 0; is_final < 2; is_final++)
                for (int append = 0; append < 2; append++)
                    add(WRITE_RETURN, key("write_kind", is_final, append),
                        DIRECTED | COMBINED);
            add(WRITE_RETURN, "successive_final_writes", DIRECTED | RANDOM | COMBINED);
            add(WRITE_RETURN, "publication_after_final", DIRECTED | RANDOM | COMBINED);
            add(WRITE_RETURN, "publication_with_old_singleton_pop", DIRECTED | COMBINED);
            add(WRITE_RETURN, "append_with_distinct_tx_and_abort_lookup", DIRECTED | COMBINED);
        endfunction

        function void register_ecn();
            for (int ecn = 0; ecn < 4; ecn++)
                for (int enabled = 0; enabled < 2; enabled++)
                    for (int relation = 0; relation < 3; relation++)
                        for (int grant = 0; grant < 2; grant++)
                            for (int tx = 0; tx < 2; tx++)
                                for (int cleanup = 0; cleanup < 3; cleanup++)
                                    add(ECN, key("pre_h", ecn, enabled, relation, grant, tx, cleanup),
                                        COMBINED |
                                        (relation == 1 && enabled != 0 ? DIRECTED : categories_t'(0)) |
                                        (enabled != 0 && (grant + tx + cleanup != 0) ? RANDOM : categories_t'(0)));
            for (int relation = 0; relation < 3; relation++) begin
                for (int delta = 0; delta < 3; delta++)
                    add(ECN, key("net_credit", relation, delta),
                        DIRECTED | RANDOM | COMBINED);
                for (int physical = 0; physical < 2; physical++)
                    add(ECN, key("cleanup_completion", relation, physical), DIRECTED | COMBINED);
            end
        endfunction

        function void register_reset();
            for (int phase = RESET_CAPTURE; phase < RESET_PHASE_COUNT; phase++)
                add(EPOCH, key("reuse", phase), DIRECTED | COMBINED |
                    (phase <= RESET_RETURN || phase == RESET_MULTI_INGRESS ? RANDOM : categories_t'(0)));
        endfunction

        function int report(int output_fd, bit check_hits);
            string category[3] = '{"D", "R", "C"};
            string bit_profile = profile == PRIMARY ? "primary" : "small";
            int totals[3];
            int misses[3];
            int directed_count, random_count, random_increment, combined_count;

            foreach (required[identity]) begin
                bit d_hit = directed.exists(identity) != 0;
                bit r_hit = random_hits.exists(identity) != 0;
                bit by_category[3] = '{d_hit, r_hit, d_hit || r_hit};
                foreach (category[i]) begin
                    if (!required[identity][i])
                        continue;
                    totals[i]++;
                    if (check_hits && !by_category[i]) begin
                        misses[i]++;
                        $fdisplay(output_fd,
                            "{\"type\":\"missing\",\"configuration\":\"%s\",\"family\":\"%s\",\"identity\":\"%s\",\"category\":\"%s\"}",
                            bit_profile, families[identity], identity, category[i]);
                    end else if (!check_hits)
                        $fdisplay(output_fd,
                            "{\"type\":\"required\",\"configuration\":\"%s\",\"family\":\"%s\",\"identity\":\"%s\",\"category\":\"%s\"}",
                            bit_profile, families[identity], identity, category[i]);
                end
                directed_count += int'(d_hit);
                random_count += int'(r_hit);
                random_increment += int'(r_hit && !d_hit);
                combined_count += int'(d_hit || r_hit);
            end
            $fdisplay(output_fd,
                "{\"type\":\"summary\",\"configuration\":\"%s\",\"checked\":%s,\"D\":%0d,\"R\":%0d,\"R_minus_D\":%0d,\"union\":%0d,\"required_D\":%0d,\"required_R\":%0d,\"required_C\":%0d,\"missing_D\":%0d,\"missing_R\":%0d,\"missing_C\":%0d}",
                bit_profile, check_hits ? "true" : "false", directed_count, random_count,
                random_increment, combined_count, totals[0], totals[1], totals[2],
                misses[0], misses[1], misses[2]);
            $display("TM18_FULL_CROSS_DENOMINATORS profile=%0d D=%0d R=%0d C=%0d missing_D=%0d missing_R=%0d missing_C=%0d",
                     profile, totals[0], totals[1], totals[2], misses[0], misses[1], misses[2]);
            return misses[0] + misses[1] + misses[2];
        endfunction
    endclass
endpackage
