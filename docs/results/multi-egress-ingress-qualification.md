# TM20 production ingress qualification

| Gate | Result | Evidence |
| --- | --- | --- |
| Qualification | **HOLD** | Repaired candidate `93aa7e8262b7733addc23b9d9189385547d41115`. Draft PRs [#56](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) and [#58](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/58). |
| Repair retests | PASS | Abort-prefix and rejected-drain reproducers and legal neighbors passed in all 12 configurations. The checked regression has found no further RTL defect. [Bug log](../bugs.md) |
| Continuous simulation | PASS | 1,200 ordinary cases, 60 cold replays, eight contention soaks and 432 additional directed or extension executions. Early abort cell reuse and its legal neighbor passed in all ten configurations with real pools. [Hosted regression](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047671218) |
| Split simulation | PASS | Four partitions and both comparisons completed. Each comparison accepted 131 checked baseline inputs with 13 replays verified separately. [Partitioned run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51139571995) |
| Performance | PASS | Eight aligned PERF-01 tests delivered 9,216 transfers per port in each direction during the scoring window. All 34 supplemental tests passed. Six focused shaping cases checked binding budgets and delivery bursts over every interval. [Performance artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047247522) |
| Functional coverage | PASS | All 12 configurations have zero applicable directed, random and combined misses. Small logical full hold and exchange passed the frozen sealed fixtures. [Acceptance evidence](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Native coverage | OPEN | 276 unexplained points per primary latency and 68 per small latency. The locked compiler’s duplicate rotation probe is excluded after checking its same-instance true-branch hit. The focused audit preserves all raw points and prior hits. The independent final union recount remains open. [Coverage ledger](../../verification/multi-egress-ingress/qualification-ledger.md#native-disposition-and-policy-control-checks) |
| Detector qualification | PASS | All 35 frozen mechanisms retain their controls, including 185 TM18 fixture executions, 32 production simulation mutants and eleven formal mutants. Five additional focused checks detected the intended disposable changes and passed clean and legal-neighbor controls. [Mutation ledger](../../verification/multi-egress-ingress/qualification-ledger.md#section-12-mechanism-map) |
| Formal | OPEN | Both small latencies proved descriptor ownership, integer held-credit conservation and the retirement ordinal. Both profiles and latencies proved observed queue metadata, paired physical assignments and current links, per-queue protected spend and the empty-policy integer floor. Fixed ordered admission remains proved in all four pairs. [Evidence index](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Final Tier 3 | PENDING | The route selects four simulation partitions, two comparisons and four native gates. Dispatch awaits technical closure. |

## Commands

```sh
rtl=93aa7e8262b7733addc23b9d9189385547d41115
make doctor
make multi-egress-ingress-preparation
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --workload abort_overlap"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --workload rejected_drain_pair"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile primary --boundary store --latency 1 --workload qualification_witnesses"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile small --latency 1 --formal prove --property-group capture-declines-full-exchange --formal-depth 3"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --property-group descriptor-retirement-ordinal --profile small --latency 1 --formal prove --formal-depth 5"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --property-group empty-dynamic-floor --profile primary --latency 2 --formal prove --formal-depth 1"
python3 tools/check_light.py
```

Use the locked installation. A separate DV checkout can pass its installation checkout with `--installation`. The obligation ledger records source identities, original requirements, open mechanisms and formal diagnostics. [Obligation ledger](../../verification/multi-egress-ingress/qualification-ledger.md)

## Open items

- **Physical cell ownership, FMT-06 and FP-TX.** The small L1 joint depth-five base passed and induction remained UNKNOWN. At promotion, descriptor 0 can inherit address 14 as its first cell after descriptor 5 has retired that address. Connect accepted publication and live FIFO membership to the bound and promoted chain head. Then prove the open RX tail, link, TX and cleanup references retain their correct assignments across reuse, and that actual physical return addresses are old-owned and distinct. Apply that relation to ordered reclaim, payload generation and exactly-once retirement. [Physical diagnostics](../../verification/multi-egress-ingress/qualification-ledger.md#physical-induction-diagnostics)
- **Physical allocation and staging.** Discharge old-owned and distinct returns to apply the free bitmap population proof. Establish reserved-offer acceptance from actual old-free storage, then apply the staging and service bounds, including credit at U=0. The small six-entry bound remains conditional. Sealed small fullness evidence and checked live depth-five witnesses retain their original scope.
- **Primary descriptors and held credit.** Prove exact old FIFO membership and successor order under fresh publication. Apply observed metadata and the queue-to-scheduler handoff to close primary old-owned descriptor returns, free population and held-credit ranges. The two open rank checks at lines 217 and 220 need those population and allocation premises.
- **Dynamic admission.** Compose the masked shared-demand sum and the live nonempty integer floor. Connect actual held and shared values to the proved ranges, and carry the result through the established mask and cursor selection. Primary L2 summed-demand and live-floor checks timed out without a counterexample. [Admission ledger](../../verification/multi-egress-ingress/qualification-ledger.md#queue-metadata-and-protected-credit-cuts)
- **Native coverage.** Map and exercise or individually justify the remaining points after their proof dependencies close. The small disposition points need the actual composed occupancy bound. Recount the final checked legal-only union independently.
- **Independence.** Maintainer acceptance of the recorded post-freeze deviation is pending. The original search output is unavailable. [Independence record](../../verification/multi-egress-ingress/qualification-ledger.md)
- **Final regression.** After technical closure, dispatch one complete Tier 3 run on the final DV revision against the pinned RTL. Verify exact identities, actual execution and every mandatory archived acceptance result.

| Open native family per latency | Primary | Small |
| --- | --- | --- |
| Physical acceptance and staging occupancy | 114 | 62 |
| Held and shared credit arithmetic | 160 | 0 |
| Descriptor ranks or full disposition ring | 2 | 6 |

## Execution time

This continuation was measured from 05:29:11 UTC through 06:06:00 UTC on 2026-12-31 (36m49s). The 42 timed local formal cases used 2m15s of elaboration and 10m21s of solver and trace time, with 10m25s of overlapping wall time. SBY reported 23 PASS, 5 expected mutant failures, 8 UNKNOWN and 6 timeouts. The final 129-test lightweight run took 10.1s. Four compile-only native probes took 5.72s in Verilator. No new UVM simulation ran.

The 5 scoped hosted dispatches took 2m02s to 5m27s each. Dispatch to the first formal job took 41s to 4m17s. The formal jobs accumulated 13m01s of runner time. The hosted intervals occupied 10m53s of wall time after overlap. The union of timed local SBY and hosted intervals leaves 17m54s outside those intervals. The separately timed lightweight and Verilator checks were excluded from that union.

Discovery results and source-free RTL reproducers are linked from the bug log. [Discovery history](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/e30daf5c9693562bfa8d7cad13126c9993b4ed8c/docs/results/multi-egress-ingress-qualification.md)
