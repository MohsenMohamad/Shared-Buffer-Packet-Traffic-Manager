# TM20 production ingress qualification

| Gate | Result | Evidence |
| --- | --- | --- |
| Qualification | **HOLD** | Repaired candidate `93aa7e8262b7733addc23b9d9189385547d41115`. RTL [#56](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) and DV [#58](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/58) are draft. |
| Repair retests | PASS | Abort-prefix and rejected-drain reproducers and legal neighbors passed in all 12 configurations. No additional reachable RTL defect was found. [Bug log](../bugs.md) |
| Continuous and split simulation | PASS | 1,200 ordinary cases, 60 cold replays, eight soaks and 432 directed or extension executions. Early abort cell reuse and its neighbor passed at all ten real-pool boundaries. Four split partitions and both exact comparisons passed. [Continuous run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047671218) [Split run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51139571995) |
| Performance | PASS | Eight PERF-01 cases delivered 9,216 transfers per port in each direction in the scoring window. All 34 supplemental cases passed. Six focused shaping cases checked binding budgets and bursts. [Performance artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047247522) |
| Functional coverage | PASS | All 12 configurations have zero applicable directed, random and combined misses. The frozen sealed fixtures cover small logical full hold and exchange. [Acceptance evidence](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Native coverage | PASS on checked archives | Zero unexplained points in both profiles at both latencies. The independent legal-only recount preserves 49,507 raw keys per primary latency and 23,769 per small latency. [Native audit](../../verification/multi-egress-ingress/qualification-ledger.md#exact-native-closure-at-production-geometry) |
| Detector qualification | PASS | All 35 frozen mechanisms retain their controls, including 185 TM18 fixture executions, 32 simulation mutants and eleven formal mutants. Follow-up mutants exercise accepted publication, FIFO refill, held-credit arithmetic, physical binding and retirement. [Mutation evidence](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Formal | PASS on scoped proofs | Both profiles passed accepted publication, FIFO and descriptor ownership, fixed and live dynamic admission, frame banks and ordered retirement. The verified reset and preservation cuts compose actual physical ownership, cleanup, staged service and live TX payload at both latencies. [Assumption map](../../verification/multi-egress-ingress/qualification-ledger.md#applying-the-primary-physical-composition) |
| Final Tier 3 | PENDING | The complete route selects four simulation partitions, two exact comparisons and four fresh native gates in addition to the registered formal and mutation suites. |

## Proof and native evidence

- **Accepted writes and logical ownership.** The registered publication and abort prefix derive their first address from the accepted ordinal-zero write. Primary FIFO reset and arbitrary-old-edge preservation prove exact membership and successor order. Primary descriptor composition then establishes ownership, old-free ranks and integer held credit. Live admission uses that credit with protected spend and widened dynamic cost. [Publication](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52952842568) [FIFO](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52955754482) [Descriptors](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52956260537) [Admission](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52954347828)
- **Small physical ownership.** Reset and arbitrary-old-edge preservation cover assignment, live links, publication, TX and abort return, exact bitmap population and no same-edge reuse. The wrong interior return address failed at steps 27 and 28. The legal one-cell neighbors returned their correct addresses at steps 26 and 27. [Physical proof](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52957604018)
- **Small staging and native points.** Every reserved offer accepts a physical write, total stage use is at most two, the receiving suffix is at most one, and the status population is at most six. The archive audit newly accounts for 10 expressions, 26 rising and 32 falling toggles per latency. [Service bounds](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53211281986)
- **Primary frame frontiers.** Both latencies passed unbounded bank and retirement-ordinal induction. The wrong bank address and omitted interior return were detected, and legal prefetched successors reached steps 27 and 28. [Frame frontiers](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53210594321)
- **Primary physical preservation cuts.** Both latencies passed the old-consumer return, next-edge TX and cleanup address, paired allocated-bit and adjacent-link checks with their stated live-reference premises. The reset-based wrong-return and wrong-second-read mutants failed at the intended assertions. The legal neighbors passed. [Returns](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53212537629) [Consumers](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53213091694) [Paired links](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53213754501)
- **Primary extent and service.** Reset and next-edge checks connect the written extent to the current RX, publication, TX and cleanup generation. The unbounded interval and staged-service proofs establish at most three staged entries and one receiving suffix entry. The final 114 missing native identities per latency were accounted for without changing the raw databases. [Extent proof](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53214631209) [Service proof](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53214967701)

## Open items

- **Independence.** Explicit maintainer acceptance of the recorded post-freeze deviation is pending. The historical search output is unavailable. [Independence record](../../verification/multi-egress-ingress/qualification-ledger.md)
- **Final regression.** Verify the complete Tier 3 run against the pinned candidate, including actual case populations, source identities and archived acceptance.

## Commands

```sh
rtl=93aa7e8262b7733addc23b9d9189385547d41115
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile small --latency 1 --property-group small-physical-ownership-step --formal bmc --formal-depth 2"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile small --latency 2 --property-group small-receiving-suffix-bound --formal prove --formal-depth 5"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile primary --latency 2 --property-group published-frame-lifetime --formal prove --formal-depth 5"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile primary --latency 2 --property-group primary-paired-assignment-step --formal bmc --formal-depth 2"
python3 tools/check_repository.py
python3 tools/check_light.py
```

Use the locked installation. A separate DV checkout can select it with `--installation`. The [evidence index](../../verification/multi-egress-ingress/qualification-evidence.json) records candidate identities, artifact IDs and digests, control steps and exact scoped counts.

## Execution time

The proof and audit windows were 10:58:55–11:39:42 UTC on 2026-12-31 and 22:37:00–23:21:38 UTC on 2027-01-01 (85m25s total). The 87 timed formal cases used 8m16s for build/elaboration and 14m28s for solver and trace work. Outcomes were 62 PASS, 7 intended mutant failures, 6 UNKNOWN, 5 timeouts and 7 arbitrary-state diagnostics.

The 13 scoped hosted formal runs occupied 41m18s of overlapping wall time and 38m26s of formal runner time. The union of measured local and hosted work was 55m20s. The other 30m05s includes implementation, archive review and validation. The 130-test lightweight check took 10.012s.
