# TM19 ingress candidate

| Gate | Result |
| --- | --- |
| Verdict | **HOLD**. RTL `f0fd31b867ab1bdcae5ff36b088855fc7bb02c3f`. |
| Base | `cae6a7f8e13a8438cdbf6d47d29a7c8566eeffee` includes #54 and #55. Doctor passed. #54 main-push CI passed. GitHub returned no main-push run or check for the #55 SHA. |
| Designer | Verilator, Slang, declarations and repository checks passed. Seeds 17, 31 and 53 and seed-17 replay passed at both latencies in both profiles. |
| PERF-01 | 9,216 captures per ingress and 9,216 transfers per egress for all four workloads at L=1 and L=2. Zero blocked-capture and ready-idle egress edges during measurement. |
| Hosted | Full hosted CI failed. All four ingress designer jobs passed. Ingress preparation and 24 Memory/TX registered-merge validation jobs failed. [Exact RTL run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50321754541) |
| Independent binding | Source-free candidate command returned nonzero NOT_RUN. TM20 owns binding. |

| Configuration | Area / incremental (µm²) | Setup / hold / reset removal (ns) | Capacitance count / worst (fF) | Transition count / worst (ns) | Clock / reset / data fanout |
| --- | ---: | ---: | ---: | ---: | ---: |
| Primary L=1 | 751,459.0 / +170,847.0 | +0.99681 / -0.00935 / -0.14368 | 621 / -8.72812 (_474127_/ZN) | 2 / -0.01014 (_474127_/ZN) | 63,277 / 4,235 / 10 |
| Primary L=2 | 751,506.1 / +170,862.2 | +0.95900 / -0.01969 / -0.14368 | 619 / -8.72812 (_474128_/ZN) | 2 / -0.01014 (_474128_/ZN) | 63,283 / 4,241 / 10 |
| Small L=1 | 205,011.5 / +56,426.6 | +3.56606 / -0.00935 / -0.14368 | 11 / -7.19829 (_99675_/ZN) | 0 / — | 22,674 / 1,125 / 10 |
| Small L=2 | 210,735.3 / +56,103.7 | +3.61124 / -0.01969 / -0.14368 | 10 / -5.82573 (_97758_/ZN) | 0 / — | 23,704 / 1,130 / 10 |

| Focused setup slack (ns) | Primary L=1 / L=2 | Small L=1 / L=2 |
| --- | ---: | ---: |
| Admission dynamic | +2.788 / +2.804 | +5.491 / +5.588 |
| Prefix accounting / descriptor projection | +2.542, +3.261 / +2.557, +3.300 | +6.291, +6.654 / +6.385, +6.730 |
| Capture and staging eligibility | +2.801 / +2.818 | +6.356 / +6.412 |
| Write address / data / link append | +5.771, +6.960, +8.546 / +5.771, +6.951, +8.546 | +9.006, +9.096, +9.044 / +9.036, +9.106, +9.044 |
| Final write / publication ECN | +8.814, +6.928 / +8.814, +6.928 | +9.108, +7.162 / +9.121, +7.162 |
| Cleanup address, link data, credit return | +8.793, +9.135, +5.685 / +8.793, +9.135, +5.687 | +9.263, +9.467, +8.393 / +9.263, +9.467, +8.513 |
| TX return / read path | +6.582, +5.159 / +6.608, +5.159 | +7.077, +6.903 / +7.075, +6.994 |

| Workload | Frames per port through drain | Bytes per port through drain | Window bytes, ingress / egress |
| --- | ---: | ---: | ---: |
| 60 B | 1,408 | 84,480 | 69,120 / 69,120 |
| 65 B | 1,252 | 81,380 | 66,560 / 66,560 |
| 1,536 B | 59 | 90,624 | 73,728 / 73,728 |
| Mixed | 182 | 90,184 | 73,181 / 73,165 |

PERF-01 sampled edges 2,048–11,263. Mixed window boundaries differ by interface. Peak capture/stage/status occupancy was 1/3/2 per ingress. Peak assigned cells were 108.
R01 used Nangate45 typical, 10 ns, 2 ns max and 0.2 ns min data I/O, 0.10 ns uncertainty and reference reset release. Recovery slack was +7.93947 ns in all four maps. Fanout limit is undefined. Hold, removal and electrical checks are diagnostic.
All 15 focused setup groups had valid paths in each configuration. The primary maps constrain 1,830 outputs and 63,277/63,283 registers. The small maps constrain 596 outputs and 22,674/23,704 registers.
Incremental area subtracts the separately mapped pooled path and, in small, the identical mapped store. It includes four staged cells per ingress, capture and context state, and speculative admission logic. Primary L=1 area increased 30,669.3 µm² over the serial-prefix trial. The primary map treats the 524,288 payload bits as external SRAM. Small maps 8,192 payload bits.

## Commands

```sh
export CXX=g++-14
source .tools/activate.sh
make doctor
make multi-egress-declarations lint repo-check
for profile in primary small; do
  for latency in 1 2; do
    python3 dv/designer/ingress_smoke.py --profile "$profile" --latency "$latency"
    python3 dv/designer/ingress_sta.py --profile "$profile" --latency "$latency"
    python3 dv/designer/ingress_sta.py --profile "$profile" --latency "$latency" --baseline-only
  done
done
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision f0fd31b867ab1bdcae5ff36b088855fc7bb02c3f"
```

[Production source order and transitive headers](../../dv/designer/ingress_sources.py). [Pinned tool identities](../../tools/dependencies.json). CI artifacts include exact source digests, endpoint counts, path reports and netlists.

## Open items

- Sample pre-edge actions and post-edge state. Use `datapath.rx.g_ingress[*].lane`, `datapath.pooled.system`, `datapath.pooled.pools` and the actual RAM pins. [Ingress observation contract](../spec/ingress.md#passive-observation)
- Capture declines full exchange. Staging exchanges with an accepted local write. A granted prefix write commits on a coincident abort. Cleanup completes on the last reclaim or first zero-cell grant. Dynamic minimums are prepared on stopped edges, including the RUN commit edge.
- The largest primary capacitance violation is at a NOR4 driver feeding ten mux loads. Clock and reset fanout in the table are ideal-clock reference diagnostics.
- Primary SRAM macro timing and area, physical electrical repair, post-CTS hold, raw reset release and CSR integration remain open.
- Hosted ingress preparation failed while executing the reviewed projection. All 35 published input blobs matched their reviewed IDs, and the hosted merge tree matched the candidate tree. Memory/TX qualification failed at installation and registered-merge validation. [Hosted job results](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50321754541)
