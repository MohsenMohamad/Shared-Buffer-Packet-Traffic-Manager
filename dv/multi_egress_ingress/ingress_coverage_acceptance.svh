    // Run the frozen structural fixtures with their own registry. Only the
    // structural_stage rows are assigned exclusively to those fixtures.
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
