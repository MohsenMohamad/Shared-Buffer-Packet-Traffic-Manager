# TM20 production ingress qualification

| Gate | Result | Evidence |
| --- | --- | --- |
| Qualification | **HOLD** | Repaired candidate `93aa7e8262b7733addc23b9d9189385547d41115`. Draft PRs [#56](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) and [#58](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/58). |
| Repair retests | PASS | Abort-prefix and rejected-drain reproducers and legal neighbors passed in all 12 configurations. The checked regression has found no further RTL defect. [Bug log](../bugs.md) |
| Continuous simulation | PASS | 1,200 ordinary cases, 60 cold replays, eight contention soaks and 432 additional directed or extension executions. [Hosted regression](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047671218) |
| Split simulation | PASS | Four partitions and both comparisons completed. Each comparison accepted 131 checked baseline inputs with 13 replays verified separately. [Partitioned run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51139571995) |
| Performance | PASS | Eight aligned PERF-01 tests delivered 9,216 transfers per port in each direction during the scoring window. All 34 supplemental tests passed. [Performance artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047247522) |
| Functional coverage | OPEN | All six primary configurations passed. Applicable D/R/C misses are 2/0/0 in each small configuration. [Exact worklists](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Native coverage | OPEN | Merged archives leave 529 unexplained points per primary latency and 246 per small latency after the proved materialized-count bounds. Point populations and hits were preserved. [Native artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52141227741) |
| Detector qualification | OPEN | 185 TM18 detector fixture executions, 32 production simulation mutants and eleven formal mutants passed. One formal mutant uses the frozen sealed RTL component boundary. [Mutation ledger](../../verification/multi-egress-ingress/qualification-ledger.md#section-12-mechanism-map) |
| Formal | OPEN | Both profiles and latencies have proofs for capture/status FIFOs, stage pointers, receive suffix and position bounds, drain isolation, abort reservation/installation, installed cleanup release and deadline, and TX read arbitration/due route, accepted-return gating, frame promotion, terminal return pulses and presentation from an available head. Composed descriptor ownership, conservation and physical reclaim ordering remain open. |
| Final Tier 3 | PENDING | The normal route uses the four partitions and requires both coverage comparisons. The final full run awaits closure. |

## Commands

```sh
rtl=93aa7e8262b7733addc23b9d9189385547d41115
make doctor
make multi-egress-ingress-preparation
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --workload abort_overlap"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --workload rejected_drain_pair"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile primary --boundary store --latency 1 --workload qualification_witnesses"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile small --latency 1 --formal prove --property-group capture-declines-full-exchange --formal-depth 3"
python3 tools/check_light.py
```

Use the locked installation. A separate DV checkout can pass its installation checkout with `--installation`. The obligation ledger records source identities, original requirements, open mechanisms and formal diagnostics. [Obligation ledger](../../verification/multi-egress-ingress/qualification-ledger.md)

## Open items

- **DV, functional.** Small still needs full disposition hold and exchange. The live SV union passed every applicable primary identity, including two completions on one depth-eight edge. Production transport-cross acceptance remains open.
- **DV, exclusions.** Three capture identities, four deferred cleanup identities and abort-write cancellation are inapplicable by candidate-specific unbounded proofs. The ledger retains the raw denominators and TM18 alternatives. Seven structural staging identities have their own live fixture result.
- **DV, native.** Classify merged points by exact hierarchy and direction, exercise reachable gaps, and justify each remaining exclusion. Adjusted lines and branches are complete in both profiles. Expressions are 1,470/1,588 in primary and 710/782 in small.
- **DV, mutations.** The 35-mechanism ledger records the intended detectors, exact activation and controls. Full-staging discard now has passing mutation evidence on the production lane in its frozen sealed fixture.
- **Formal.** The small descriptor-pool count lemma passed at both latencies. Discharge its caller preconditions and close symbolic descriptor lifetime, the relationship between the ordered TX buffer and the active scheduler frame. Physical write count, first reclaim address and all mark-edge covers closed in both profiles and latencies. Composed ordered reclaim and descriptor reuse still require proof.
- **Formal, environment.** Discharge caller assumptions at composition. Due-route and read-service safety proved with DRR and shaping in all four pairs. The focused cover run reached all nine primary TX witnesses at both latencies. Extend the remaining affected claims to legal scheduler configurations. Preserve arbitrary legal stalls and resets and reach the mandatory covers.
- **Independence.** The discovery record retains five earlier designer-path search results. Source manifests and the independent oracle audit remain in the ledger.
- **Execution.** After closure, request one Tier 3 regression on the final DV commit and verify source identities, job selection and artifacts.

Discovery results and source-free RTL reproducers are linked from the bug log. [Discovery history](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/e30daf5c9693562bfa8d7cad13126c9993b4ed8c/docs/results/multi-egress-ingress-qualification.md)
