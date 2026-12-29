# TM20 production ingress qualification

| Gate | Result | Evidence |
| --- | --- | --- |
| Qualification | **HOLD** | Repaired candidate `93aa7e8262b7733addc23b9d9189385547d41115`. Draft PRs [#56](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) and [#58](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/58). |
| Repair retests | PASS | Abort-prefix and rejected-drain reproducers and legal neighbors passed in all 12 configurations. The checked regression has found no further RTL defect. [Bug log](../bugs.md) |
| Continuous simulation | PASS | 1,200 ordinary cases, 60 cold replays, eight contention soaks and 432 additional directed or extension executions. Early abort cell reuse and its legal neighbor passed in all ten configurations with real pools. [Hosted regression](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047671218) |
| Split simulation | PASS | Four partitions and both comparisons completed. Each comparison accepted 131 checked baseline inputs with 13 replays verified separately. [Partitioned run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51139571995) |
| Performance | PASS | Eight aligned PERF-01 tests delivered 9,216 transfers per port in each direction during the scoring window. All 34 supplemental tests passed. Six focused shaping cases checked binding budgets and delivery bursts over every interval. [Performance artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047247522) |
| Functional coverage | PASS | All 12 configurations have zero applicable directed, random and combined misses. Small logical full hold and exchange passed the frozen sealed fixtures. [Acceptance evidence](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Native coverage | OPEN | 351 unexplained points per primary latency and 107 per small latency. The small-profile reserved-credit witness and proof resolved 17 points per latency. All raw points and prior hits were preserved. [Focused native witness](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52455414491) |
| Detector qualification | PASS | 185 TM18 detector fixture executions, 32 production simulation mutants and eleven formal mutants passed. One formal mutant uses the frozen sealed RTL component boundary. [Mutation ledger](../../verification/multi-egress-ingress/qualification-ledger.md#section-12-mechanism-map) |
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

- **DV, directed.** The audited archives cover the rotating admission grids, 384 ECN epochs per configuration, and all physical TX return lanes with cleanup. The remaining items are exact raw route/class and multi-source cleanup crosses, stage geometry and physical address/chain cases, disposition reuse and small dual completion, and cancellation of an offered grant before commit. The transport reset witnesses passed in eight configurations.
- **DV, native.** Adjusted lines and branches are complete. Expressions are 1,471/1,513 in primary and 710/736 in small. The primary reserved-credit event projection and the old-free bitmap premise for physical staged writes are the next proof boundaries. Remaining expressions and toggle directions require a checked legal transition or a proved exclusion.
- **Formal.** Connect symbolic cell and descriptor owners across the free maps, receive, queue, scheduler/TX and cleanup. The pool lemmas need distinct old-owned returns, and TX slot ordering needs validated queue binding metadata. Physical write count, first reclaim address, append order, old-link reads and mark-edge covers passed in both profiles and latencies. FMT-06 still needs live link generations and exactly-once reclaim and release. Admission needs dynamic floor and selected-mask proofs, the primary fixed queue-index partition, and actual credit range and conservation.
- **Formal, environment.** Discharge caller assumptions at composition. Due-route and read-service safety proved with DRR and shaping in all four pairs. The focused cover run reached all nine primary TX witnesses at both latencies. Extend the remaining affected claims to legal scheduler configurations. Preserve arbitrary legal stalls and resets and reach the mandatory covers.
- **Independence.** The contract and merged model support the post-freeze shaping checks. The record lacks the exact search output. Maintainer acceptance of the procedural deviation is pending.
- **Execution.** After closure, request one Tier 3 regression on the final DV commit and verify source identities, job selection and artifacts.

Discovery results and source-free RTL reproducers are linked from the bug log. [Discovery history](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/e30daf5c9693562bfa8d7cad13126c9993b4ed8c/docs/results/multi-egress-ingress-qualification.md)
