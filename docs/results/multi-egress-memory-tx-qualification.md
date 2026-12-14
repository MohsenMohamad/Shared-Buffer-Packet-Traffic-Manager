| Qualification | Result |
| --- | --- |
| Verdict | **MERGED-SOURCE PASS** for RTL merge `50ee82b300e82448542d459667f6fb5a5237a162` (#50). |
| Pre-merge verdict | **PRE-MERGE PASS** for original RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2`. |
| Pre-merge execution | DV `3db1706631e01fe4b79655cf318db37a6ee07017`, combined tree `6f264fd6a8ebb85045410732b6fd8719d2713b9e`. All 24 qualification matrix jobs and the final gate passed. [Hosted run 49103475334](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334) |
| Ownership and conservation | Small L=1 and L=2 passed unbounded safety with Bitwuzla induction depth 4. Primary L=1 and L=2 passed BMC at depth 28. Small admits fragmented chains independently of address order. [Scope and primary applicability](../../dv/multi_egress_memory_tx/qualification-boundaries.md#fp-tx-reduced-proof-applicability) |
| Reachability | In all four configurations, composed BMC passed depth 17, composed overlap covers reached within depth 96, and all ownership covers reached within depth 64. The ownership covers exercise promotion while issuing, concurrent retirement and capture, repeated lifetimes, and reuse after reset. [Cover steps](../../dv/multi_egress_memory_tx/qualification-boundaries.md#final-hosted-fp-tx-evidence) |
| Production partitions | All nine established unbounded partitions passed in all four configurations. The registered partition covers passed. [Partition artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334#artifacts) |
| Mutation qualification | The established simulation and formal mutation gates passed. Both new small-profile ownership plants reached their intended assertions at both latencies. All four legal neighbors passed depth-18 BMC. [Mutation witnesses](../../dv/multi_egress_memory_tx/qualification-boundaries.md#final-hosted-fp-tx-evidence) |
| Frozen and directed simulation | All 12 campaigns passed. The 800 workload cases, 40 cold replays, eight length sweeps and four stress cases retained their functional gates. Stage C passed the frozen seeds and reset/reuse on every nonzero egress at each latency. [Reset and reuse](../../dv/multi_egress_memory_tx/qualification-boundaries.md#final-pooled-reset-and-reuse) |
| Native coverage | **COVERAGE PASS.** The independent merges agreed for all 12 configurations across 892 legal databases. The final reset witness hit all 26 open counters and lost zero. [Point-level audit](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334/artifacts/16672372375) |
| Archived evidence | The frozen native baseline is DV `e82288a4ed9b0aaa5af6cfae78c7f570f0f33df8`. Prior unbounded partitions, composed and mutation evidence, ownership timeouts, inconclusive induction and component timing retain their original execution identities. [Frozen native baseline](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49093394862) · [Prior qualification](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/49bb704bf7010e41396302f1493c38e0b126b94b/docs/results/multi-egress-memory-tx-qualification.md) |

## Commands

```sh
rtl=50ee82b300e82448542d459667f6fb5a5237a162
make doctor
make multi-egress-memory-tx-candidate RUN_ARGS="--profile small --latency all --candidate-revision $rtl --formal prove --formal-partition ownership --formal-depth 4 --timeout 180"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile primary --latency all --candidate-revision $rtl --formal bmc --formal-partition ownership --formal-depth 28 --timeout 360"
gh workflow run toolchain.yml --ref dv/multi-egress-memory-tx-qualification -f memory_tx_native_baseline=49103475334 -f memory_tx_final_qualification=true
```

## Merged-source confirmation

The qualified candidate and actual merge designate complete tree `227b9f9b6c842b83692a9e1a7961455832df1efc`, including production tree `8dd23f3fa0f9fb73713b9aec7828a8efe0d3abe5`. Main was at that merge when DV was updated. [Main-push CI](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49105757292) · [Source and coverage provenance](../../dv/multi_egress_memory_tx/qualification-boundaries.md#merged-source-identity-and-coverage-comparison)

Hosted DV `548abafaa76c523b2b6a532ce543a7be98d043a2` executed combined tree `e847e61e977fc8e132ace0867d5b600e5aa6fbd9`. All 24 matrix jobs, native review and the final gate passed. All 1,460 case manifests and 120 tool checks matched the pre-merge result and execution set. The sampled functional witness records and formal cover steps matched. The small arbitrary-chain unbounded proof and primary contiguous-chain depth-28 BMC passed at both latencies. [Merged qualification](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49120993094) · [PR checks](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/51/checks)

The legal-only recount used 892 databases in 12 configurations. Against pre-merge, zero points were gained and zero lost. Against the frozen baseline, 26 points were gained and zero lost. Zero points remained unexplained. [Both native comparisons](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49120993094/artifacts/16680485204)

## Open items

The merged-source qualification has zero open gates. [PR #51](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/51)
merged at `1280fdd9053042a17be99af4b781fbba963d332a`. Live ingress and
cleanup composition, end-to-end throughput, raw reset release and integrated
timing remain separate integration gates.
