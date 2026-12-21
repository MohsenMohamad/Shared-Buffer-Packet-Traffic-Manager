# TM19 ingress staging repair candidate

| Gate | Result |
| --- | --- |
| Verdict | **REPAIRED CANDIDATE READY FOR INDEPENDENT RETEST** |
| Tested identities | Original `f7a135ede38edb34b040cead6d8fb83d6237243b`. Repaired `93aa7e8262b7733addc23b9d9189385547d41115`. Base `d423a1afe25e6c5e6f821a155f54741eecfd2894`. Hosted merge tree `4afa4f8be0c74b541dc01fc4aa79f9f9a2d4bb6d` matches the repaired tree. |
| Production change | `rtl/multi_egress/tm_ingress_lane.sv` is the sole production file changed. The abort-edge prefix still commits on a granted write. |
| Abort prefix | The count excluded the accepted head from the abort suffix, but the tail stepped back over it. The original small L=1 case accepted the prefix at edge 10 and stranded the valid same-tag successor. The repair passed all four configurations, including exact successor payload, position-zero write and next-edge publication, one physical reclaim and one FRAME_ERROR. The first-beat legal neighbor passed before and after with zero physical reclaims. |
| Rejected drain | An older write matched a stale receiving slot after rejection and decremented the zero suffix count. The original small L=1 case accepted the older write at edge 11 and failed the suffix assertion. The repair passed all four configurations, including both older frames committing and delivering once and one BAD_ROUTE. The first-beat TLAST neighbor passed before and after. |
| Invariants | Tail equals head plus completed occupancy modulo four. For a write W, closure C, and remaining abort suffix A, head advances by W, tail by C−A, and occupancy by C−W−A. Completed entries plus any partial fit in four slots. A live receiving context owns a contiguous suffix. Drain owns no receive slot or assembly. |
| Directed and random | All four profile and latency configurations passed seeds 17, 31 and 53, exact seed-17 replay, and complete drain. Directed cases also passed for multi-cell committed prefixes, gap/reject overlap, competing older write and younger abort, consecutive rejects, successor admission, wrap and reuse across all ingresses, staged reset and cleanup reset. The isolated lane probe verified multiple unwritten suffix entries, a full-ring exchange and simultaneous old write and closing cell. |
| PERF-01 | All eight primary datapath workloads passed. Each ingress captured and each egress transferred exactly 9,216 beats during edges 2,048–11,263. Frame and byte totals matched through drain. |
| PERF-01 drain | Per port at both latencies, 60 B drained 1,408 frames / 84,480 bytes, 65 B drained 1,252 / 81,380, 1,536 B drained 59 / 90,624, and mixed drained 182 / 90,184. |
| Local gates | Pinned doctor, repository, 96 lightweight tests, registration, 25 focused CI tests, Verilator lint and Slang declarations and elaboration passed. |
| Hosted Tier 3 | All 58 required jobs passed, including all four ingress designer campaigns, all 24 Memory/TX entries and scoped merge identity checks, all 368 TM18 cases, and the repository, registration and summary gates. |
| Findings | The two ownership defects are pending independent retest. The designer checks found no additional production RTL defect. |

The area and timing tables show original → repaired. Incremental area excludes the matched mapped pooled path and, for small, the identical mapped store. All 15 focused path groups have valid setup paths in every configuration.

| Config | Mapped area (µm²) | Incremental area (µm²) | Worst setup (ns) |
| --- | ---: | ---: | ---: |
| Primary L=1 | 751,459.0 → 752,229.9 | +170,847.0 → +171,617.9 | +0.99681 → +1.05646 |
| Primary L=2 | 751,506.1 → 751,902.7 | +170,862.2 → +171,258.8 | +0.95900 → +1.04729 |
| Small L=1 | 205,011.5 → 205,032.5 | +56,426.6 → +56,447.6 | +3.56606 → +3.62456 |
| Small L=2 | 210,735.3 → 210,709.8 | +56,103.7 → +56,078.1 | +3.61124 → +3.58265 |

| Focused paths (ns) | Primary L=1 | Primary L=2 | Small L=1 | Small L=2 |
| --- | ---: | ---: | ---: | ---: |
| Admission | 2.788 → 2.803 | 2.804 → 2.799 | 5.491 → 5.531 | 5.588 → 5.525 |
| Prefix accounting | 2.542 → 2.573 | 2.557 → 2.577 | 6.291 → 6.373 | 6.385 → 6.340 |
| Descriptor projection | 3.261 → 3.289 | 3.300 → 3.293 | 6.654 → 6.710 | 6.730 → 6.666 |
| Capture / staging | 2.801 → 2.761 | 2.818 → 2.778 | 6.356 → 6.426 | 6.412 → 6.356 |
| Write arbitration to RAM | 6.960 → 6.946 | 6.951 → 6.948 | 9.096 → 9.082 | 9.106 → 9.090 |
| RAM write address | 5.771 → 5.766 | 5.771 → 5.766 | 9.006 → 9.006 | 9.036 → 9.036 |
| RAM write data | 6.960 → 6.946 | 6.951 → 6.948 | 9.096 → 9.082 | 9.106 → 9.090 |
| Link append | 8.546 → 8.541 | 8.546 → 8.542 | 9.044 → 8.974 | 9.044 → 8.976 |
| Final write / publication | 8.814 → 8.799 | 8.814 → 8.800 | 9.108 → 9.110 | 9.121 → 9.111 |
| Publication ECN | 6.928 → 6.928 | 6.928 → 6.928 | 7.162 → 7.162 | 7.162 → 7.162 |
| Cleanup traversal | 8.793 → 8.793 | 8.793 → 8.793 | 9.263 → 9.235 | 9.263 → 9.262 |
| Cleanup link data | 9.135 → 9.135 | 9.135 → 9.135 | 9.467 → 9.439 | 9.467 → 9.466 |
| Cleanup credit return | 5.685 → 5.660 | 5.687 → 5.652 | 8.393 → 8.465 | 8.513 → 8.460 |
| TX credit return | 6.582 → 6.594 | 6.608 → 6.594 | 7.077 → 7.080 | 7.075 → 7.076 |
| RAM read | 5.159 → 5.139 | 5.159 → 5.158 | 6.903 → 6.897 | 6.994 → 6.994 |

| Config | Hold / reset removal (ns) | Capacitance count / worst (fF) | Transition count / worst (ns) | Clock / reset / data sinks |
| --- | ---: | ---: | ---: | ---: |
| Primary L=1 | -0.00935 / -0.14368 | 621 / -8.72812 → 617 / -8.72812 | 2 / -0.01014 → 2 / -0.01014 | 63277 / 4235 / 10 |
| Primary L=2 | -0.01969 / -0.14368 | 619 / -8.72812 → 616 / -8.72812 | 2 / -0.01014 → 2 / -0.01014 | 63283 / 4241 / 10 |
| Small L=1 | -0.00935 / -0.14368 | 11 / -7.19829 → 10 / -4.73195 | 0 / — → 0 / — | 22674 / 1125 / 10 |
| Small L=2 | -0.01969 / -0.14368 | 10 / -5.82573 → 10 / -5.82573 | 0 / — → 0 / — | 23704 / 1130 / 10 |

R01 uses Nangate45 typical, a 10 ns clock, 2 ns max and 0.2 ns min data I/O, 0.10 ns uncertainty and reference reset release. Recovery remained +7.93947 ns. Hold and removal values are unchanged. Liberty has no fanout limit. Primary uses an external 524,288-bit payload SRAM interface and small maps 8,192 bits. The reports include the electrical endpoints and net names.

## Commands

```sh
export CXX=g++-14
source .tools/activate.sh
make doctor
make lint multi-egress-declarations
python3 tools/check_repository.py
python3 tools/check_light.py
python3 tools/check_ci_registration.py --base d423a1afe25e6c5e6f821a155f54741eecfd2894
python3 -m unittest discover -s tests/toolchain -p 'test_ci_*.py'
for profile in primary small; do
  for latency in 1 2; do
    python3 dv/designer/ingress_smoke.py --profile "$profile" --latency "$latency"
    python3 dv/designer/ingress_sta.py --profile "$profile" --latency "$latency"
    python3 dv/designer/ingress_sta.py --profile "$profile" --latency "$latency" --baseline-only
  done
done
```

Use `--staging-only` for the focused simulator cases. Replay the before comparison in a disposable checkout of the repaired commit with the sole production file restored from the original SHA. Select the two failing witnesses and their first-beat neighbors by case index 0–3 in the simulator. CI artifacts hold manifests, logs, endpoint reports and netlists. [Hosted evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50696806829)

## Open items

- Independently retest both repairs against the frozen verification on the exact repaired source and close the two defect records with that evidence.
- Primary SRAM macro timing and area, physical electrical repair, post-CTS hold, raw reset release and CSR integration remain open.
