# TM20 production ingress qualification

| Gate | Result | Evidence |
| --- | --- | --- |
| Qualification | **HOLD** | Repaired candidate `93aa7e8262b7733addc23b9d9189385547d41115`. Draft PRs [#56](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) and [#58](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/58). |
| Repair retests | PASS | Abort-prefix and rejected-drain reproducers and legal neighbors passed in all 12 configurations. The checked regression has found no further RTL defect. [Bug log](../bugs.md) |
| Continuous simulation | PASS | 1,200 ordinary cases, 60 cold replays, eight contention soaks and 432 additional directed or extension executions. Early abort cell reuse and its legal neighbor passed in all ten configurations with real pools. [Hosted regression](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047671218) |
| Split simulation | PASS | Four partitions and both comparisons completed. Each comparison accepted 131 checked baseline inputs with 13 replays verified separately. [Partitioned run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51139571995) |
| Performance | PASS | Eight aligned PERF-01 tests delivered 9,216 transfers per port in each direction during the scoring window. All 34 supplemental tests passed. Six focused shaping cases checked binding budgets and delivery bursts over every interval. [Performance artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047247522) |
| Functional coverage | PASS | All 12 configurations have zero applicable directed, random and combined misses. Small logical full hold and exchange passed the frozen sealed fixtures. [Acceptance evidence](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Native coverage | OPEN | 277 unexplained points per primary latency and 69 per small latency. The latest exact exclusions follow from serviced capture framing, ordered appends and the small integer held-credit bound. The archive union preserves all raw points and prior hits. [Coverage ledger](../../verification/multi-egress-ingress/qualification-ledger.md#native-disposition-and-policy-control-checks) |
| Detector qualification | PASS | 185 TM18 detector fixture executions, 32 production simulation mutants and eleven formal mutants passed. All 35 frozen mechanisms retain their qualified controls. The new admission projection mutations failed their intended assertions at both small latencies. [Admission controls](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52829411237) [Mutation ledger](../../verification/multi-egress-ingress/qualification-ledger.md#section-12-mechanism-map) |
| Formal | OPEN | Composed descriptor ownership and population and integer U plus held-credit conservation passed in small at both RAM latencies. Publication extent, TX pointer updates and configured cleanup deadline passed in all four formal pairs. The advertised small free count equals U plus reserved credit. Fixed ordered admission passed at the boundary in both profiles. Physical bitmap correspondence and FMT-06 reclaim ordering remain open. [Small descriptor proof](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52768099201) [Physical walks](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52824861898) |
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

- **DV, directed.** Admission, reset, dual disposition completion, ordered reuse and fragmented descending chains passed across the 12 configurations. The eight composed configurations checked concurrent physical reads and writes at distinct addresses. Full-stage and small full-ring cases retain separate sealed evidence. The small ring is bounded by six entries conditional on physical write acceptance. Discharge that prerequisite before applying the bound to the live ring or making additional native exclusions.
- **DV, native.** Adjusted lines and branches are complete. Expressions are 1,474/1,491 in primary and 710/721 in small. The open families per latency are listed below. Resolve the staging family by proving physical write acceptance and applying the occupancy bounds. Inspect the rotation expression at the exact coverage probe against a checked one-winner write or reclaim trace.
- **Formal.** Extend descriptor queue applicability to primary. Connect physical cell owners across the free maps, RX, queues, TX and cleanup. The cell-pool lemma needs distinct old-owned returns, and TX still needs live chain and payload generations. FMT-06 needs ordered, exactly-once reclaim and release. Dynamic admission still needs the primary shared-demand and floor cuts and the legal pre-edge operand composition. The selected-table proof covers resolution and projection in both policies. Primary queue applicability is also needed for its held-credit bound.
- **Formal, environment.** Discharge caller assumptions at composition. Due-route and read-service safety proved with DRR and shaping in all four pairs. The focused cover run reached all nine primary TX witnesses at both latencies. Early cell reuse, repeated descriptor and cell lifetimes, and post-reset terminal delivery reached in all four formal pairs. The credited old-free write at U=0 reached in both small pairs. Extend the remaining caller proofs to legal scheduler configurations and preserve arbitrary stalls and resets.
- **Independence.** The contract and merged model support the post-freeze shaping checks. The record lacks the exact search output. Maintainer acceptance of the procedural deviation is pending.
- **Execution.** After closure, request one Tier 3 regression on the final DV commit and verify source identities, job selection and artifacts.

| Open native family per latency | Primary | Small |
| --- | --- | --- |
| Physical acceptance and staging occupancy | 114 | 62 |
| Held and shared credit arithmetic | 160 | 0 |
| Rotation expression for the first eligible lane | 1 | 1 |
| Descriptor ranks or full disposition ring | 2 | 6 |

## Execution time

The timed sample of 45 local formal cases used 2m24s of elaboration and 6m13s for solver work and traces. The final lightweight test suite took 11.5s. This continuation used archived simulation evidence and ran no new local UVM simulations.

The ten focused hosted dispatches took 1m29s to 4m23s each. Time from dispatch to the targeted jobs starting was 33s to 1m40s, including preparation. Their accumulated runner time was 48m07s across parallel jobs.

Discovery results and source-free RTL reproducers are linked from the bug log. [Discovery history](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/e30daf5c9693562bfa8d7cad13126c9993b4ed8c/docs/results/multi-egress-ingress-qualification.md)
