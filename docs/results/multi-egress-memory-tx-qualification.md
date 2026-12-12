| Qualification | Result |
| --- | --- |
| Verdict | **HOLD** for RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2` (#50). General ownership composition and native code coverage review remain open. |
| Previous complete hosted simulation | Eight A/B campaigns and all four C jobs passed at DV `d3448b63f07ffdaa327f765800b0a5fa06244135`, tree `c08fe689ede72e024964b3cf94ad570b5ae8ec05`. All 24 compact archives audited. The run has 800 workload cases, 40 cold replays, four 65,536-edge stress cases, eight length sweeps and eight directed/write-oracle closures. Every candidate manifest matched the registered source digests. [Run 48997696635](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48997696635) |
| Selected hosted qualification | DV `13705dd7747b7e52a369f3528638606639926370`, tree `eb062a6de5c9c6511a216e6adf67e8befd41fd81`. Eight A/B and four C jobs PASS, including 800 workload cases, 40 cold replays, four 65,536-edge stress cases, eight all-length sweeps, eight write-oracle and SV coverage closures, and both balanced-service cases. All 24 compact archives audited. All 1,396 candidate manifests match the registered RTL and DV source identities. Overall memory/TX result is HOLD with four focused formal cover job failures. [Run 49026741376](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49026741376) |
| SV functional coverage, A and B each | Primary L=1 directed/combined/random 112/118, 118/118, 47/47. Primary L=2 117/122, 122/122, 47/47. Small L=1 62/66, 66/66, 39/39. Small L=2 67/70, 70/70, 39/39. Inactive DRR quanta were legal. |
| Earlier execution identities | The initial local/hosted simulation, service and formal results and R01 timing scope remain in the archived report. [Report at d3448b6](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/d3448b63f07ffdaa327f765800b0a5fa06244135/docs/results/multi-egress-memory-tx-qualification.md) |
| Primary balanced component service | Both hosted cases PASS at `13705dd`. Local L=1 and L=2 also passed at DV `eadd29217662b051c21f39902d31411debcec343`, tree `e2e5569d29199a9a40bbe053354e8b00599b4037`, cases `cd3a837c` and `cc51f80a`. Every lane delivered 9,216 beats and 73,165 useful bytes on 9,216 ready edges after 2,048 warm-up edges. Zero ingress backpressure in-window. All 182 frames per source reconciled through drain. |
| Legacy mixture replay | At the same DV identity, L=1 delivered 8,841–9,113 and L=2 delivered 8,997–9,101 beats per lane. All 959 L=1 and 672 L=2 ready-idle lane-edges accounted for below. No eligible beat withheld or queued binding missed. |
| FP-TX established unbounded partitions | All four configurations PASS at `d3448b6` for arbiter, tracked store and returns with SMTBMC Bitwuzla, and slots with ABC PDR. Reader PASS at `251e812` and full-width serializer PASS at `6d1e680` with Bitwuzla. Production return-path PASS at `251e812` with ABC PDR. [Proof boundaries and premises](../../dv/multi_egress_memory_tx/qualification-boundaries.md#fp-tx-proof-obligations) |
| FP-TX final partition jobs | All four PASS at `13705dd`, including the 512-bit physical payload and complete cell-reference writing proof and arbitrary-address link proof. Bitwuzla induction depth 12 for wiring and links. The link cover exercises concurrent distinct operations and rewriting. |
| FP-TX focused integration | Small L=1 BMC depth 17 PASS in 69 s at `9157f92` with SMTBMC Bitwuzla. At `d3448b6` depth 48 Bitwuzla unbounded primary L=1/2 timed out at 2,400 s and small L=1/2 returned UNKNOWN after 1,075/1,052 s. Depth-48 covers took 39/45 s primary and 11/9 s small. Reset, consecutive issue, maximum address, stalled offer and concurrent returns reached. Triple overlap reached in the slot partition. |
| FP-TX final focused integration | Bitwuzla BMC depth 17 PASS in 6/8 s primary and 15/16 s small. The depth-48 cover jobs failed on `c_exchange` alone after 28/43 s primary and 10/13 s small. The slot partition covers this overlap. |
| RTL mutation evidence | All 76 primary A/B triples passed at `13705dd` across both latencies. Clean trigger, named fault detection and plant-enabled legal neighbor passed for L=2 bank select in both profiles. Archived overlays matched their recorded hashes. The L=2 stage-B short-test shutdown failure at `d09a1e1` is retained, with all 19 repaired local triples passing at `eb285f4`, case `d3565462`. [Trigger and neighbor stimuli](../../dv/multi_egress_memory_tx/qualification-boundaries.md#simulation-mutation-stimuli) |
| Stalled return formal mutation | Clean held/accepted final covers and PDR PASS in all four configurations. The production `tm_memory_tx` integration plant reached `a_return` with a valid frame-final beat held ready-low in all four. Both Yosys checks confirmed the modified signal and `tm_tx_returns.tx_present` in the assertion cone at `13705dd`. |
| Native code coverage | The final A/B aggregate misses have point-specific reasons. Stage C has 588 directional toggle points still open. Standalone small L=2 store pilot reached line 2/2, branch 6/6, expression 5/5 and 1,037/1,037 in each direction. [Denominators, explanations and dependency qualifications](../../dv/multi_egress_memory_tx/qualification-boundaries.md#coverage-scope) |
| R01 candidate timing | Setup and area gated. Capacitance, transition and fanout are “not repaired at trial-map stage”. Hold is “pre-CTS, not evaluated”. Primary SRAM macro area and internal timing are unmeasured. [Public timing report](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/blob/582ba3cae05fa85efcd0ade827d56ef567bd11d2/docs/results/multi-egress-memory-tx-candidate.md) |

## Commands

```sh
rtl=582ba3cae05fa85efcd0ade827d56ef567bd11d2
make doctor
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --candidate-revision $rtl"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile primary --latency all --service-only --candidate-revision $rtl"
for stage in A B; do
  make multi-egress-memory-tx-candidate RUN_ARGS="--profile primary --latency all --stage $stage --rtl-mutations --candidate-revision $rtl"
done
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency 2 --store-only --rtl-mutations --candidate-revision $rtl"
make multi-egress-memory-tx-candidate RUN_ARGS="--profile all --latency all --formal bmc --formal-plant stalled-return --formal-depth 22 --timeout 120 --candidate-revision $rtl"
```

The hosted partition commands, engine selection, depth and wall limits are in the workflow. [CI configuration](../../.github/workflows/toolchain.yml)

## Mixed-length service investigation

The legacy generator capped live frames at three per destination, generated synthetic descriptor availability, randomized class and interleaved writes by descriptor. It already registered publication after each final write. The balanced experiment has four dense independent sources with aligned lengths 60, 65, 1,536, 64, 129, 1,518, 61 and 513. It models finite RX/admission staging, routes ingress + 1 modulo 4, uses class 0 packet RR with shaping off, writes staged cells in ingress order with a rotating ingress arbiter and retains registered publication. A run ledger checks byte and ownership reconciliation after all inputs stop.

| Earliest cause in the legacy replay | L=1 | L=2 | Independent edge witness |
| --- | ---: | ---: | --- |
| Admitted frame still in modeled writer schedule | 562 | 286 | L=1 lane 3, edge 2233 writes descriptor 170 while lane 3 still waits for descriptor 10. Its final write is 2234. |
| Final write | 53 | 34 | L=1 lane 0, edge 2225 writes the final cell of descriptor 171. Its publication must wait until 2226. |
| Registered publication visibility | 73 | 49 | Edge 2226 publishes descriptor 171. Its first binding opportunity is 2227. |
| Binding visibility | 77 | 53 | Edge 2227 binds descriptor 171. Read selection first sees the new owner at 2228. |
| Read issue | 81 | 65 | Lane 0 issues at 2228. The L=1 route is due at 2229, so the serializer cannot offer at 2228. |
| Read arbitration | 10 | 9 | L=1 lane 3 binds at 2789 and requests at 2790. RR selects lane 1 first, then lane 3 at 2791. Lane 3 captures at 2792. |
| RAM response and visibility | 103 | 176 | L=2 lane 1 publishes at 3355, binds at 3356 and loses to lane 3 at 3357. Lane 1 issues at 3358, waits at 3359, captures at 3360 and is first eligible at 3361. |

Modeled source starvation with no reservation, assembly visibility, prefetch credit, queued-unbound work and eligible-withheld all had zero legacy misses. Balanced service exercised read contention at both latencies without ready-idle gaps. Full integrated PERF-01 remains an integration-stage gate.

## Open items

- Prove scheduler ownership and committed-chain correspondence across repeated promotion, retirement, reset and reuse. Discharge ordered physical head to active owner association, exactly-once retirement and stale-access exclusion under arbitrary stalls. Reach the overlap cover through general composition.
- Close or specifically explain the 588 remaining stage-C toggle points. Confirm A/B native coverage with an independent recount that omits the expected negative tests.
