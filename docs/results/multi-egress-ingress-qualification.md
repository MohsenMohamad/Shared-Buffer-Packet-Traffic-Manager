# TM20 production ingress qualification

| Gate | Result | Evidence |
| --- | --- | --- |
| Qualification | **HOLD** | Repaired candidate `93aa7e8262b7733addc23b9d9189385547d41115`. RTL [#56](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) and DV [#58](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/58) are draft. |
| Repair retests | PASS | Abort-prefix and rejected-drain reproducers and legal neighbors passed in all 12 configurations. No additional reachable RTL defect was found. [Bug log](../bugs.md) |
| Continuous and split simulation | PASS | The Tier 3 logs contain all 1,718 registered baseline cases and 150 cold replays. Both split comparisons accepted every applicable functional bin. Earlier directed early-reuse and legal-neighbor cases passed at all ten real-pool boundaries. [Tier 3 artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53215669535) |
| Performance | PASS | Eight PERF-01 cases delivered 9,216 transfers per port in each direction in the scoring window. All 34 supplemental cases passed. Six focused shaping cases checked binding budgets and bursts. [Performance artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/51047247522) |
| Functional coverage | PASS | All 12 configurations have zero applicable directed, random and combined misses. The frozen sealed fixtures cover small logical full hold and exchange. [Acceptance evidence](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Native coverage | PASS on checked archives | Zero unexplained points in both profiles at both latencies. Fresh gates passed in primary L2 and both small latencies. The primary L1 job reached its runner limit after 120 baselines and nine replays, leaving 36 executions and a fresh aggregate pending. [Native audit](../../verification/multi-egress-ingress/qualification-ledger.md#exact-native-closure-at-production-geometry) |
| Detector qualification | PASS | All 35 frozen mechanisms retain their controls, including 185 TM18 fixture executions, 32 simulation mutants and eleven formal mutants. Follow-up mutants exercise accepted publication, FIFO refill, held-credit arithmetic, physical binding and retirement. [Mutation evidence](../../verification/multi-egress-ingress/qualification-evidence.json) |
| Formal | Scoped evidence verified, final gate failed | The reset and preservation cuts compose publication, FIFO and descriptor ownership, admission, physical ownership, cleanup, staged service and live TX payload. The Tier 3 formal logs contain 45 timeout and 17 inconclusive proof/cover executions. None reported a failing reset-based assertion. [Tier 3 audit](../../verification/multi-egress-ingress/qualification-ledger.md#tier-3-execution-and-recovery) |
| Final Tier 3 | **FAIL** | The single complete run tested DV `4cdb4421dd5e49a60a937642b30b0398ff3fe026` and the pinned RTL. GitHub records 121 successful jobs, 32 failed formal jobs, one failed summary, one cancelled native job and three skipped jobs. [Final regression](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53215669535) |

## Proof and native evidence

- **Accepted writes and logical ownership.** The registered publication and abort prefix derive their first address from the accepted ordinal-zero write. Primary FIFO reset and arbitrary-old-edge preservation prove exact membership and successor order. Primary descriptor composition then establishes ownership, old-free ranks and integer held credit. Live admission uses that credit with protected spend and widened dynamic cost. [Publication](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52952842568) [FIFO](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52955754482) [Descriptors](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52956260537) [Admission](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52954347828)
- **Small physical ownership.** Reset and arbitrary-old-edge preservation cover assignment, live links, publication, TX and abort return, exact bitmap population and no same-edge reuse. The wrong interior return address failed at steps 27 and 28. The legal one-cell neighbors returned their correct addresses at steps 26 and 27. [Physical proof](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52957604018)
- **Small staging and native points.** Every reserved offer accepts a physical write, total stage use is at most two, the receiving suffix is at most one, and the status population is at most six. The archive audit newly accounts for 10 expressions, 26 rising and 32 falling toggles per latency. [Service bounds](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53211281986)
- **Primary frame frontiers.** Both latencies passed unbounded bank and retirement-ordinal induction. The wrong bank address and omitted interior return were detected, and legal prefetched successors reached steps 27 and 28. [Frame frontiers](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53210594321)
- **Primary physical preservation cuts.** Both latencies passed the old-consumer return, next-edge TX and cleanup address, paired allocated-bit and adjacent-link checks with their stated live-reference premises. The reset-based wrong-return and wrong-second-read mutants failed at the intended assertions. The legal neighbors passed. [Returns](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53212537629) [Consumers](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53213091694) [Paired links](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53213754501)
- **Primary extent and service.** Reset and next-edge checks connect the written extent to the current RX, publication, TX and cleanup generation. The unbounded interval and staged-service proofs establish at most three staged entries and one receiving suffix entry. The final 114 missing native identities per latency were accounted for without changing the raw databases. [Extent proof](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53214631209) [Service proof](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53214967701)

## Open items

- **Independence.** Explicit maintainer acceptance of the recorded post-freeze deviation is pending. The historical search output is unavailable. [Independence record](../../verification/multi-egress-ingress/qualification-ledger.md)
- **Final regression.** The first cleanup-mark blocker was corrected and passed a focused run in all four configurations. The 64-byte faulty-reservation mutant failed both small latencies at step 10. The 65-byte legal neighbor reached the checked mark at step 11. The remaining final formal failures and the cancelled primary L1 native job retain their original run disposition. [Cleanup-mark recovery](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/53295354264)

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
