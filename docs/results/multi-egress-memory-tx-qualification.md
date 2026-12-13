| Qualification | Result |
| --- | --- |
| Verdict | **HOLD** for RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2` (#50). General FP-TX ownership remains open. TM17 records a separate **COVERAGE HOLD**. |
| Follow-up hosted execution | DV `dbb504ca6e293bb7209820754b1bc7db18eec142`, combined tree `7d3883bd27689e816efbfdc5fe277aeddab02be7`. All 24 compact archives audited against registered source digests. The 1,476 candidate manifests record 1,464 PASS, eight timeouts and four inconclusive attempts. The nonpassing cases are confined to the new unbounded proofs and the deepest attempted BMC bounds. [Hosted run 49063306602](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602) |
| Frozen A/B and C simulation | PASS in all configurations. 800 workload cases, 40 cold replays, four 65,536-edge stress cases, eight all-length sweeps and all write-oracle cases passed. All eight directed logs contain the expected event detectors and all 18 reset/reuse bins. Combined and random-only gates closed. [Scope and native denominators](../../dv/multi_egress_memory_tx/qualification-boundaries.md#follow-up-native-results) |
| Pooled ownership witnesses | All 12 C seed logs show six occupied slots, promotion with live prefetch, concurrent TX and cleanup lookup, and reset with a read in flight. Real allocations supply the fragmented chains, maximum-length traffic, varied classes and metadata, and address/descriptor turnover. |
| Primary balanced component service | 9,216 beats per lane with zero ready-idle edges at both latencies. The original mixture and edge-by-edge diagnosis remain in the previous qualification report. Integrated PERF-01 remains an integration-stage gate. [Service evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/70114b17a4f8c39d6967d875f2b082705fa340af/docs/results/multi-egress-memory-tx-qualification.md#mixed-length-service-investigation) |
| Mutations | All 76 A/B clean, named fault and legal-neighbor triples passed. Both L=2 bank-select triples and all four actual stalled-return cone checks passed. Archived overlays match their recorded hashes. |
| Established formal evidence | All nine unbounded partitions passed in each configuration. The original focused composition again passed depth-17 BMC in all four. The original overlap miss follows from its two-cell traffic schedule. [Earlier results and execution identities](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/70114b17a4f8c39d6967d875f2b082705fa340af/docs/results/multi-egress-memory-tx-qualification.md) |
| New production-composed covers | PASS at both profiles and latencies. Issue, capture and retirement coincide in a single egress. Promotion during successor capture and three retired frames per lane also reached. [Trace edges, owners, addresses and slots](../../dv/multi_egress_memory_tx/qualification-boundaries.md#hosted-overlap-witnesses) |
| Ownership BMC | Small L=1/2 passed depth 36, up to 34 RUN samples and three minimum-size completed lifetimes. Primary L=1/2 passed depth 28, up to 26 RUN samples and two minimum-size completed lifetimes. All five non-vacuity covers reached in every configuration. The next attempted bounds timed out in all four. [Proofs and bounds](../../dv/multi_egress_memory_tx/qualification-boundaries.md#hosted-ownership-results) |
| Unbounded ownership | Depth-24 Bitwuzla induction was inconclusive on head ownership in primary L=1 and small L=2, and on cell conservation in primary L=2 and small L=1. ABC PDR timed out at 480 seconds in all four. The lane harness uses contiguous chains and one payload token per lifetime. |
| TM17 native coverage | All 12 hosted campaigns passed with DV `47d8302003de55f9d047ff85227fe7df36dbbc95`. Independent runner recounts matched the aggregates from 880 legal databases. There were 11,870 additional hits and zero lost baseline hits. The unresolved directional toggles fell from 17,780 to **5,610** across 103 families. Stage A retains 88, B retains 226 and C retains 5,296. [Raw and adjusted counts, cross-boundary evidence and ranked families](../../dv/multi_egress_memory_tx/qualification-boundaries.md#tm17-hosted-native-results) |

## Commands

```sh
rtl=582ba3cae05fa85efcd0ade827d56ef567bd11d2
make doctor
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --candidate-revision $rtl"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --candidate-revision $rtl --formal cover --formal-partition overlap --formal-depth 96 --timeout 900"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --candidate-revision $rtl --formal cover --formal-partition ownership --formal-depth 64 --timeout 300"
```

The workflow records the proof order, BMC fallback depths, wall limits, and mutation commands. [CI configuration](../../.github/workflows/toolchain.yml)

## Open items

- Maintainer decision for FP-TX. Accept the recorded BMC bounds as bounded evidence, or keep HOLD for general unbounded closure. The remaining property is the invariant connecting active and successor ownership to the ordered physical head and conservation of all live cells across arbitrary promotion and reuse, including fragmented chains. The B/C directed and stress cases independently exercise the matching hazards.
- Close the 5,610 remaining directional toggle points. The largest families are per-queue held credits, link-table successors and successor lengths. The archive ranks every unresolved family with its exact point count and proposed resolution. [Ranked native review](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49070083347/artifacts/16657319595)
