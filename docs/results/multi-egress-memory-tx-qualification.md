| Qualification | Result |
| --- | --- |
| Verdict | **HOLD** for RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2` (#50). |
| Base and freeze | Main `1e0c331` includes #49, freeze `276b4bd`, and its corrections. |
| A — controller | Local small L=1 directed PASS at DV `bc3dc73`, including the production serializer witnesses. |
| B — scheduler, links and store | Local small L=1 directed PASS at DV `4fa2b5f` with 28 frozen event detectors and 18 reset/reuse bins. |
| C — pooled composition | Hosted PASS for both profiles and latencies at DV `9157f92`, seeds 17, 31 and 53. Checks cover all TX lanes plus cleanup, merged allocation/return deltas, early reuse and complete pool recovery. |
| Flat and banked store pins | PASS at DV `4fa2b5f`, both profiles and latencies. Each small variant checked 1,073 delayed reads over 16 addresses. Each primary variant checked 4,097 over 1,024 addresses. |
| Hosted campaigns at DV `9157f92` | A small L=1/2 and primary L=1, plus B small L=1/2 passed. Each job ran 100 workload/seed cases, five cold replays, directed checks, the all-length sweep, all three write-oracle plants and SV coverage closure. Both small B stress runs passed. |
| FP-TX unbounded partitions | Arbiter PASS in all four configurations with Bitwuzla at DV `8f332bd`. Small tracked-store L=1/2 PASS with Bitwuzla k-induction in 1/6 s at `4fa2b5f`. Primary L=1 hosted tracked-store PASS at `9157f92`. Small slot L=1/2 PASS with ABC PDR in 37/46 s at `bc27fe3`. |
| FP-TX bounded and covers | Small L=1 composed BMC to depth 17 PASS with Bitwuzla, 69 s at `9157f92`. Primary L=2 slots cover reached issue + capture + retirement at step 5 and six occupied slots with unread work at step 8. |
| FP-TX composed unbounded | Small L=1 timed out at 180 s with Bitwuzla at `4db9539` and ABC PDR at `9157f92`. The composed harness supplies one 65-byte frame per lane per reset epoch. |
| Formal plants | Named counterexamples for delayed route, wrong physical capture destination, excess credit, late presentation and premature descriptor return. The composed stalled-return plant timed out at 150 s. |
| RTL simulation plants | Primary L=1 A PASS for all 19 controller/TX plants and the dormant overlay baseline at DV `8b5b25e`. Small L=2 wrong-bank detection PASS at `9157f92`. |
| Primary B fixed-length service | Both latencies delivered 9,216 beats per lane with zero ready-idle edges at each of 60, 65 and 1,536 bytes. Useful bytes per lane were 69,120, 66,560 and 73,728. The measured window followed 2,048 warm-up edges. DV `9157f92` (L=1) and `bc27fe3` (L=2, serial native build retry). |
| Primary B repeating mixture | L=1 delivered 8,841–9,113 beats and 70,205–72,341 bytes per lane. L=2 delivered 8,997–9,101 beats and 71,443–72,257 bytes per lane. Ready-idle edges split between no active owner and an active owner awaiting its first cell in both latencies. |
| Primary B independent lengths | L=1 gave 6,403 beats on the stalled lane and 8,890–9,012 on ready lanes. L=2 gave 6,383 and 8,773–8,861. Case records include supplied work, useful bytes, arbitration wait, occupancy and first-cell misses per egress. |
| Code coverage | Hosted A small L=1/2 hit 56/57 and 57/57 line points. Primary L=1 A hit 56/57. B small L=1/2 hit 131/137 and 138/143. Local primary B service L=1/2 hit 131/137 and 130/135. |
| R01 candidate timing | Setup and area gated in #50. Capacitance, transition and fanout are “not repaired at trial-map stage”. Hold is “pre-CTS, not evaluated”. Primary SRAM macro area and internal timing are unmeasured. |

## Commands

```sh
rtl_revision=582ba3cae05fa85efcd0ade827d56ef567bd11d2
make doctor
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --candidate-revision $rtl_revision"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --candidate-revision $rtl_revision --store-only"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile primary --latency all --candidate-revision $rtl_revision --service-only"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile primary --latency all --stage A --candidate-revision $rtl_revision --rtl-mutations"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile small --latency all --candidate-revision $rtl_revision --formal prove --timeout 180"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile small --latency all --candidate-revision $rtl_revision --formal prove-pdr --formal-partition slots --timeout 150"
```

## Open items

- Close the remainder of the A/B matrix and verify all archived case manifests. The primary B stress cases and full-matrix coverage review remain open. Rerun the latest DV revision with legal values in the inactive DRR quantum fields.
- Finish the L=2 controller/TX plant campaign and qualify plant-specific legal neighbors. The dormant overlay and the unmodified witnesses passed.
- Discharge the composed unbounded and primary-only FP-TX obligations, including promotion, reuse and the remaining production covers. The tracked-store partition uses one symbolic payload bit at full address geometry. Sink stalls remain arbitrary in safety.
- Complete code coverage review for the full matrix. The pilot misses at `tm_class_select:22`, `tm_drr_state:46/50/83` and `tm_token_bucket:27` require DRR or shaping selections. The L=1 `tm_tx_routes:26` point is the absent additional delay stage. The small directed misses at `tm_queue_head_cache:31`, `tm_queue_links:17` and `tm_queue_merge:32` require a queued successor link.
- Close the full hosted matrix. Inspected pooled artifacts match all 39 registered RTL and header digests to #50. Their effective trees are `474639ddf378d5522974afe1a825fda5a3e37299` and `87bef2668f20d08f7b7ad6f6bd72f8098cc10b76`. [First hosted run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48994123227) · [Seeded hosted run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48995389645)
- Keep PERF-01 and merged-source confirmation for their integration gates. [Public timing report](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/582ba3cae05fa85efcd0ade827d56ef567bd11d2/docs/results/multi-egress-memory-tx-candidate.md)
