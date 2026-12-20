# TM20 discovery hold

| Qualification | Status | Evidence |
| --- | --- | --- |
| Pinned main and TM18 preparation | PASS | Main `d423a1a` includes #55 and #57. Pinned doctor passed. All 368 TM18 cases passed locally and in the existing hosted preparation gate. |
| Production boundaries | PASS, scoped | Standalone, real pools, external RAM and actual storage built in all 12 boundary/configuration pairs. Legal-length sweeps and the abort neighbor passed in each. |
| Production continuous traffic | Partial | Twenty-four hosted scarcity cases passed at both composed boundaries and latencies, with small seeds 257, 353 and 653 and primary seeds 193, 601 and 751. Other hosted random cases terminated early. Sixty seed-17 cold replays were unexecuted after baseline failures. |
| Abort-prefix staging | Confirmed RTL defect | Small/L=1 mixed seed 17 failed `WRITE_GRANT` at edge 135. The two-frame case failed at edge 24 across all 12 pairs. Its neighbor passed. Small/L=1 control BMC reached `a_empty_stage_pointers` at step 15. |
| Rejected drain with older write | Confirmed RTL defect | Local small/L=1 three-frame witness failed independent `RECEIVING_STAGE_SUFFIX` at 15. Its neighbor delivered both good frames. Hosted contention seed 131 hit embedded `assert_stage_suffix` at 715 on small ingress 1 and 3817 on primary ingress 3, before any committed abort-prefix write. |
| PERF-01 | PASS, primary L=1 and L=2 | All eight cases passed. Each of the 60-, 65-, 1,536-byte and mixed sequences accepted exactly 9,216 beats per port in each direction on edges 2048–11263 and reconciled through drain. |
| Supplemental primary/L=1 | PASS / blocked during execution | Offset, independent lengths, rotating destination, stalled sink and held-final release passed. Short/long incast and all three shaping cases hit the confirmed rejected-drain defect. Beat-130 hit `assert_chain_tail` after a committed abort-prefix write. |
| Formal | PASS, scoped / open | Small/L=1 cleanup rotation and reclaim cadence proved by induction. Primary/L=1 cursor and immediate-action partition proved. Small/L=1 descriptor, allocation and TX BMC passed at depth 12. Small/L=2 mark accounting BMC passed at depth 16. |
| Detector qualification | PASS, scoped | Hosted `READY_MISSING` at 5, `SERVICE` at 6 and `WRITE_BYTES` at 16 with clean controls. Local cleanup-cursor mutation reached its named property with a passing clean BMC. |
| Native coverage | OPEN | Hosted successful runs yielded 14,121 unexplained points per primary latency and 8,241 per small latency. Point-level databases retain hierarchy and direction. |
| Verdict | **DISCOVERY HOLD** | Two production ingress ownership defects require RTL repair. |

## Commands

```sh
rtl=f7a135ede38edb34b040cead6d8fb83d6237243b
make doctor
make multi-egress-ingress-preparation
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --workload abort_overlap"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --workload abort_neighbor"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile small --boundary store --latency 1 --workload rejected_drain_pair"
for latency in 1 2; do make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --latency $latency --performance"; done
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile small --latency 1 --formal bmc --property-group control --formal-depth 18 --timeout 180"
```

Use the pinned installation. Pass its checkout through `--installation` when
the DV worktree is separate. The [campaign matrix](../../verification/multi-egress-ingress/campaigns.json)
pins the TM18 freeze, reviewed preparation and merged preparation identities.

## Discovery evidence

- The abort-tail failure preceded sampled `WRITE_BYTES` failures (small contention 71 and primary malformed 257), `TX_WRITE_ASSOCIATION` failures (small mixed 17 and primary contention 257) and `assert_chain_tail` failures (small contention 269 and primary contention 17). The artifacts retain separate signatures for all configurations and seeds. [Abort-prefix witness](../bugs.md#ingress-stage-tail-rewinds-a-prefix-that-committed-on-the-abort-edge) · [Rejected-drain witness](../bugs.md#rejected-frame-drain-consumes-the-previous-frames-staging-suffix-count)
- All 38 ingress artifacts in the existing hosted run were reviewed. They record attempted cases, failures, runtime limits and unexecuted replays. Hosted DV was `6cdea4e8c992b799fab57da50c0d42e0054753c5` and the effective tree was `f32297f5718babdb7668cf9cb968a5ccff0887d1`. RTL PR #56's `ed48b542` changes only its results document relative to the tested candidate. [Hosted evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50501293678)
- Local run IDs and DV/effective-tree pairs are `tm20-bb41162882a3` (`dbff1fd/1ba3c9d`, mixed 17), `tm20-c0f821c1cad9` (`63558a2/a23f97e`, abort pair), `tm20-b0f32daa839c` (`611df59/eb23d8e`, staging counterexample) and `tm20-b74d5b14a30c` (`3d302ba/e89f62e`, drain pair).
- PERF-01 runs were `tm20-fe1ffc05ba8f` (`2a6bb4f/5ec58c1`, L=1) and `tm20-52f0922d5269` (`d70c28d/8f80d87`, L=2). Supplemental primary/L=1 used the same L=1 binary in `tm20-perf02-primary-l1`. The strengthened small/L=1 cleanup proof was `tm20-e4af45126c47` (`3a1be27/88ad14b`), and its cursor mutation was `tm20-087b48ef1087` (`dc2da55/72c8281`).
- Hosted native hits/total by kind, identical at L=1 and L=2 per profile. Primary line 107/110, branch 374/388, expression 1,339/1,489, rising toggle 16,680/23,524, falling toggle 16,414/23,524. Small 72/74, 226/240, 640/733, 7,318/11,183, 6,916/11,183. Raw and adjusted denominators were identical. No exclusions were applied.
- Primary/L=2 ECN, admission and reset directed cases missed their intended overlap with physical returns. These are DV stimulus failures. The dynamic case hit its 240-second limit. ECN and overlap now support arming a real held final beat. Runtime closure of those updated fixtures and the rest of the new targeted matrix remains open.
- The DV branch fixes the hosted PERF CLI selection error, duplicate formal labels, a disposition width diagnostic, SBY timeout cleanup and misclassification of Verilator's physical observer fatal. The reduced drain pair verified the updated classification with the original binary. A forbidden hosted log redirect was bypassed by using the published workflow artifacts.

## Open items and repair retests

1. Pin the repaired #56 source. Run both directed pairs across the four boundaries in both profiles and both applicable latencies. Require clean pairs and exact delivered bytes and dispositions. Replay store/small/L=1 mixed 17 and both store/L=1 contention 131 traces. Check that a committed abort prefix remains accounted for and that a rejected drain cannot charge an older write to the receiving suffix. Replay the six named representative configurations above through drain and rerun small/L=1 `control` BMC at 18.
2. Complete all 12 configurations, the frozen directed and production overlap matrix, 1,200 ordinary seeded executions (20 seeds × five workloads × 12 pairs), 60 cold replays and all eight 65,536-edge seed-907 soaks. Correct the DV overlap fixtures with physical return timing and validate their legal neighbors. Diagnose distinct signatures whose causes are still open.
3. Finish FMT-06 for arbitrary future traffic and reset epochs, with mark-edge assignments, bounded cleanup, repeated turnover and exactly-once release. Bitwuzla small/L=1 passed the full cleanup base case at 12 and timed out during induction at step 2 after 240 seconds. The primary strengthened cadence attempt and small/L=2 TX cover at depth 27 were inconclusive. Prove the mark-to-grant and reclaim invariants compositionally, then discharge FP-ALLOC, FP-DESC, FP-CREDIT, control and composed FP-TX caller assumptions and reach the mandatory covers in the applicable profiles and latencies.
4. Requalify all eight PERF-01 cases. Complete supplemental small-profile and L=2 comparisons that remain unexecuted, and rerun the interrupted primary/L=1 incast, shaping and beat-130 cases. Check refill, saturation, competition and exact functional effects through drain.
5. Close the frozen and extended functional identities separately for directed, random, increment and combined sets in each required configuration. Finish the native point audit, retaining raw and adjusted denominators and justifying each exclusion from contract, elaboration or a proved invariant.
6. Rerun the frozen detector matrix with removal self-tests. Complete all required simulation and formal mutation mechanisms, passing clean controls, activated triggers, intended first-edge alarms and legal neighbors. Complete locally, then request the single final Tier 3 regression on the repaired source and inspect its actual jobs and artifacts. Keep both PRs draft and unmerged pending the qualification decision.
