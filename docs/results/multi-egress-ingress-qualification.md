# TM20 production ingress qualification

| Gate | Result | Evidence |
| --- | --- | --- |
| Qualification | **HOLD** | Repaired candidate `93aa7e8262b7733addc23b9d9189385547d41115`. Draft PRs [#56](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) and [#58](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/58). |
| Repair retests | PASS | Abort-prefix and rejected-drain reproducers and legal neighbors passed in all 12 configurations. The checked regression has found no further RTL defect. [Bug log](../bugs.md) |
| Continuous simulation | PASS | 1,200 ordinary cases, 60 cold replays, eight contention soaks and 432 additional directed or extension executions. [Hosted regression](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047671218) |
| Split simulation | PASS | Four partitions and both comparisons completed. Each comparison accepted 131 checked baseline inputs with 13 replays verified separately. [Partitioned run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51139571995) |
| Performance | PASS | Eight aligned PERF-01 tests delivered 9,216 transfers per port in each direction during the scoring window. All 34 supplemental tests passed. [Performance artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047247522) |
| Functional coverage | OPEN | The last complete checked comparison leaves applicable D/R/C misses of 22/0/23 in primary and 15/0/15–16 in small. The comparison includes checked staged reset reuse and primary disposition depth 8 with full hold/exchange. The composed comparison adds both transport crosses, leaving 20/0/21 primary and 13/0/13–14 small before the subsequent applicability and interrupted-drain observations. [Exact worklists](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Native coverage | OPEN | The merged archive and updated arithmetic and owner-field audit leave 2,263 unexplained points per primary latency and 824 per small latency. [Native archive merge](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52061831164) |
| Detector qualification | OPEN | 185 TM18 detector fixture executions, 24 production simulation mutants and five formal mutants have passing evidence. [Mutation ledger](../../verification/multi-egress-ingress/qualification-ledger.md#section-12-mechanism-map) |
| Formal | OPEN | Both profiles and latencies have proofs for capture/status FIFOs, stage pointers, drain isolation, abort reservation/installation, installed cleanup release and deadline, and TX read arbitration/due route. Composed ownership, conservation and physical abort accounting remain open. |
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

- **DV, functional.** Close the remaining framing lifetime and reset phases, small full disposition hold/exchange, and the remaining physical-return overlaps. Both the old singleton pop and the distinct three-port link overlap passed across all eight composed configurations. Record applicable D/R/C separately for each configuration and complete production transport-cross acceptance.
- **DV, exclusions.** Three capture identities, four deferred cleanup identities and abort-write cancellation are inapplicable by candidate-specific unbounded proofs. The ledger retains the raw denominators and TM18 alternatives. Seven structural staging identities have their own live fixture result.
- **DV, native.** Classify merged points by exact hierarchy and direction, exercise reachable gaps, and justify each remaining exclusion. Small adjusted line, branch and expression results are 76/76, 243/243 and 710/782.
- **DV, mutations.** Complete the 35-mechanism ledger with an independently detected production fault, a clean control and a legal neighbor for each applicable mechanism.
- **Formal.** The small descriptor-pool count lemma passed at both latencies. Discharge its caller preconditions and close symbolic descriptor lifetime, staged suffix and composed TX slot/presentation/retirement. The physical-count proof still needs the staged-suffix ownership invariant. Connect the FMT-06 deadline to accepted writes through the mark edge and prove ordered, exactly-once reclaim.
- **Formal, environment.** Discharge caller assumptions at composition. Due-route and read-service safety proved with DRR and shaping in all four pairs. The focused cover run reached all nine primary TX witnesses at both latencies. Extend the remaining affected claims to legal scheduler configurations. Preserve arbitrary legal stalls and resets and reach the mandatory covers.
- **Independence.** The discovery record retains five earlier designer-path search results. Source manifests and the independent oracle audit remain in the ledger.
- **Execution.** After closure, request one Tier 3 regression on the final DV commit and verify source identities, job selection and artifacts.

Discovery results and source-free RTL reproducers are linked from the bug log. [Discovery history](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/e30daf5c9693562bfa8d7cad13126c9993b4ed8c/docs/results/multi-egress-ingress-qualification.md)
