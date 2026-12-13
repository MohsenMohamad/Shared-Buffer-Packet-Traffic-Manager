| Qualification | Result |
| --- | --- |
| Verdict | **HOLD** for RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2` (#50). General FP-TX ownership remains open. The directed native round records a separate **COVERAGE HOLD**. |
| Follow-up hosted execution | DV `dbb504ca6e293bb7209820754b1bc7db18eec142`, combined tree `7d3883bd27689e816efbfdc5fe277aeddab02be7`. All 24 compact archives audited against registered source digests. The 1,476 candidate manifests record 1,464 PASS, eight timeouts and four inconclusive attempts. The nonpassing cases are confined to the new unbounded proofs and the deepest attempted BMC bounds. [Hosted run 49063306602](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602) |
| Frozen A/B and C simulation | PASS in all configurations. 800 workload cases, 40 cold replays, four 65,536-edge stress cases, eight all-length sweeps and all write-oracle cases passed. All eight directed logs contain the expected event detectors and all 18 reset/reuse bins. Combined and random-only gates closed. [Scope and native denominators](../../dv/multi_egress_memory_tx/qualification-boundaries.md#follow-up-native-results) |
| Pooled ownership witnesses | All 12 C seed logs show six occupied slots, promotion with live prefetch, concurrent TX and cleanup lookup, and reset with a read in flight. Real allocations supply the fragmented chains, maximum-length traffic, varied classes and metadata, and address/descriptor turnover. |
| Primary balanced component service | 9,216 beats per lane with zero ready-idle edges at both latencies. The original mixture and edge-by-edge diagnosis remain in the previous qualification report. Integrated PERF-01 remains an integration-stage gate. [Service evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/70114b17a4f8c39d6967d875f2b082705fa340af/docs/results/multi-egress-memory-tx-qualification.md#mixed-length-service-investigation) |
| Mutations | All 76 A/B clean, named fault and legal-neighbor triples passed. Both L=2 bank-select triples and all four actual stalled-return cone checks passed. Archived overlays match their recorded hashes. |
| Established formal evidence | All nine unbounded partitions passed in each configuration. The original focused composition again passed depth-17 BMC in all four. The original overlap miss follows from its two-cell traffic schedule. [Earlier results and execution identities](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/70114b17a4f8c39d6967d875f2b082705fa340af/docs/results/multi-egress-memory-tx-qualification.md) |
| New production-composed covers | PASS at both profiles and latencies. Issue, capture and retirement coincide in a single egress. Promotion during successor capture and three retired frames per lane also reached. [Trace edges, owners, addresses and slots](../../dv/multi_egress_memory_tx/qualification-boundaries.md#hosted-overlap-witnesses) |
| Ownership BMC | Small L=1/2 passed depth 36, up to 34 RUN samples and three minimum-size completed lifetimes. Primary L=1/2 passed depth 28, up to 26 RUN samples and two minimum-size completed lifetimes. All five non-vacuity covers reached in every configuration. The next attempted bounds timed out in all four. [Proofs and bounds](../../dv/multi_egress_memory_tx/qualification-boundaries.md#hosted-ownership-results) |
| Unbounded ownership | Depth-24 Bitwuzla induction was inconclusive on head ownership in primary L=1 and small L=2, and on cell conservation in primary L=2 and small L=1. ABC PDR timed out at 480 seconds in all four. The lane harness uses contiguous chains and one payload token per lifetime. |
| Directed native closure | All 12 hosted campaigns passed on DV `e82288a4ed9b0aaa5af6cfae78c7f570f0f33df8`. Independent runner recounts matched the aggregates from 888 legal databases. The run added 5,520 hits, justified 64 new exclusions and lost zero frozen hits. Unresolved points fell from 5,610 across 103 families to **26 across three families**. A and B have zero open points. [Per-configuration counts and ranked families](../../dv/multi_egress_memory_tx/qualification-boundaries.md#hosted-directed-closure-results) · [Hosted point audit](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49093394862/artifacts/16668620774) |

## Commands

```sh
rtl=582ba3cae05fa85efcd0ade827d56ef567bd11d2
make doctor
for stage in A B C; do
  make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --stage $stage --candidate-revision $rtl"
done
```

The directed campaign uses the frozen native baseline at DV `47d8302003de55f9d047ff85227fe7df36dbbc95`. The formal and mutation commands and previous results are archived separately. [Frozen hosted baseline](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49068216203) · [Archived qualification commands](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/0f550c2f41640dd6280779ce022f763208644f63/docs/results/multi-egress-memory-tx-qualification.md#commands)

## Open items

- Maintainer decision for FP-TX. Accept the recorded BMC bounds as bounded evidence, or keep HOLD for general unbounded closure. The remaining property is the invariant connecting active and successor ownership to the ordered physical head and conservation of all live cells across arbitrary promotion and reuse, including fragmented chains. The B/C directed and stress cases independently exercise the matching hazards.
- The remaining 26 points are the falling upper successor queue-ID bits at the controller, system output and reader in stage C. Reset with a live successor on a nonzero egress would exercise those three observations in one ownership and recovery test. [Ranked remaining families](../../dv/multi_egress_memory_tx/qualification-boundaries.md#directed-closure-ranking)
