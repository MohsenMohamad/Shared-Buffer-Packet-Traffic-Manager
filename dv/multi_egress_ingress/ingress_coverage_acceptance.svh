    // These exact identities come from cases accepted by all live production
    // scoreboards. Other rows in the same report are diagnostic counters.
    task automatic scan_production_composition(string list_path);
        int input_list, observation, randomized;
        string line, path, identity;
        input_list = $fopen(list_path, "r");
        if (input_list == 0)
            $fatal(1, "Cannot open production composition input list");
        while ($fgets(line, input_list) != 0) begin
            if ($sscanf(line, "%d %s", randomized, path) != 2 || !(randomized inside {0, 1}))
                $fatal(1, "Invalid production composition input entry");
            observation = $fopen(path, "r");
            if (observation == 0)
                $fatal(1, "Cannot open checked composition observations %s", path);
            while ($fgets(line, observation) != 0) begin
                if ($sscanf(line, "%s", identity) != 1)
                    $fatal(1, "Invalid composition observation in %s", path);
                case (identity)
                    "WRITE-PUBLISH-RETURN/publication_with_old_singleton_pop":
                        gate.observe(randomized == 1, WRITE_RETURN, "publication_with_old_singleton_pop");
                    "WRITE-PUBLISH-RETURN/append_with_distinct_tx_and_abort_lookup":
                        gate.observe(randomized == 1, WRITE_RETURN, "append_with_distinct_tx_and_abort_lookup");
                    default: begin end
                endcase
            end
            $fclose(observation);
        end
        $fclose(input_list);
    endtask

    // Use the frozen registry's sealed stage cases and small logical status
    // capacity cases. The primary status cases still require live hits.
    task automatic report_production_acceptance(string path, int frozen_misses);
        ingress_coverage_registry production, structural;
        categories_t inapplicable[string], fixture_only[string];
        string applicability_proof[string];
        string category[3] = '{"D", "R", "C"};
        int required_totals[3], missing[3], applicable_totals[3], open_bins[3];
        int fd, total_missing, total_open;

        production = gate;
        gate = new(profile);
        qualify_sealed_capacity();
        structural = gate;
        gate = production;
        for (int index = 0; index < 7; index++)
            fixture_only[{CAP, "/", key("structural_stage", index)}] = DIRECTED;
        if (profile == SMALL) begin
            fixture_only[{CAP, "/status_full_hold"}] = DIRECTED;
            fixture_only[{CAP, "/status_full_exchange"}] = DIRECTED;
        end

`ifdef TM20_PROVED_APPLICABILITY_93AA7E8
        // ingress.md permits declining full-pop capture exchange. The pinned
        // candidate also holds ready low without an offer. Both claims are
        // proved by capture-declines-full-exchange for both profiles and L=1/2.
        inapplicable["BASELINE/capture 2,1,1,1"] = DIRECTED | RANDOM;
        inapplicable[{CAP, "/", key("capture", 2, 1, 1, 1)}] = DIRECTED | RANDOM | COMBINED;
        inapplicable[{CAP, "/", key("capture", 2, 1, 1, 0)}] = COMBINED;
        foreach (inapplicable[identity])
            applicability_proof[identity] = "capture-declines-full-exchange";

        // The contract permits deferral with sufficient deadline margin.
        // The production cleanup-release induction proves that every grant
        // completes immediately on the last or zero cell and that every
        // nonterminal grant looks up a successor, across all four pairs.
        for (int assigned = 0; assigned < 3; assigned++) begin
            string identity = {FMT, "/", key("finish", assigned, 1)};
            inapplicable[identity] = DIRECTED | COMBINED;
            applicability_proof[identity] = "cleanup-release";
        end
        // This exact baseline row samples a grant with neither a physical
        // return nor completion while drain remains active. The joint
        // immediate/physical-count assertions rule out that deferred grant.
        inapplicable["BASELINE/cleanup 0,0,1,1"] = DIRECTED;
        applicability_proof["BASELINE/cleanup 0,0,1,1"] = "cleanup-release";

        // A cancelled mark-edge grant samples choice 1. The same ingress
        // instantiation offers every grant in both profiles and latencies.
        for (int written = 0; written < (profile == SMALL ? 2 : 3); written++)
            for (int partial = 0; partial < 2; partial++) begin
                string identity = {FMT, "/", key("material", written, 1, partial, 1)};
                inapplicable[identity] = DIRECTED | COMBINED;
                applicability_proof[identity] = "write-offer-choice";
            end
`endif

        fd = $fopen(path, "w");
        if (fd == 0)
            $fatal(1, "Cannot write production coverage acceptance %s", path);
        foreach (fixture_only[identity]) begin
            if (!production.required.exists(identity) || production.required[identity] != fixture_only[identity] ||
                !structural.directed.exists(identity))
                $fatal(1, "Missing structural coverage evidence for %s", identity);
            $fdisplay(fd, "STRUCTURAL %s D TM18_SEALED_CAPACITY_PASS", identity);
        end
        foreach (inapplicable[identity]) begin
            if (!production.required.exists(identity) || production.required[identity] != inapplicable[identity] ||
                production.directed.exists(identity) || production.random_hits.exists(identity))
                $fatal(1, "Applicability proof disagrees with frozen registry or observation for %s", identity);
            $fdisplay(fd, "INAPPLICABLE %s mask=%03b %s", identity, inapplicable[identity], applicability_proof[identity]);
        end

        foreach (production.required[identity]) begin
            bit d_hit = production.directed.exists(identity) != 0;
            bit r_hit = production.random_hits.exists(identity) != 0;
            bit hits[3] = '{d_hit, r_hit, d_hit || r_hit};
            foreach (category[index]) begin
                if (!production.required[identity][index])
                    continue;
                required_totals[index]++;
                if (!hits[index])
                    missing[index]++;
                if (fixture_only.exists(identity) || inapplicable.exists(identity))
                    continue;
                applicable_totals[index]++;
                if (!hits[index]) begin
                    open_bins[index]++;
                    $fdisplay(fd, "OPEN %s %s", identity, category[index]);
                end
            end
        end
        foreach (category[index]) begin
            total_missing += missing[index];
            total_open += open_bins[index];
            $fdisplay(fd, "%s raw_required=%0d raw_missing=%0d applicable_required=%0d applicable_missing=%0d",
                      category[index], required_totals[index], missing[index], applicable_totals[index],
                      open_bins[index]);
        end
        if (total_missing != frozen_misses ||
            (profile == PRIMARY && required_totals != '{296, 350, 1017}) ||
            (profile == SMALL && required_totals != '{249, 223, 674}))
            $fatal(1, "Incomplete or inconsistent frozen coverage denominators");
        $fclose(fd);
        $display("TM20_PRODUCTION_COVERAGE %s", total_open == 0 ? "PASS" : "HOLD");
    endtask
