# TM19 ingress candidate

| Gate | Result |
| --- | --- |
| Base | Main `cae6a7f8e13a8438cdbf6d47d29a7c8566eeffee` includes #54 and #55. Pinned doctor passed. #54 main-push CI passed. No main-push workflow run or commit check was found for the #55 merge SHA. |
| Declarations and repository | Pinned Verilator, Slang declarations and repository checks passed. |
| Designer matrix | Primary and small, flat L=1 and banked L=2. Seeds 17, 31, 53 and seed-17 replay run on the same integrated production path. All seeds and replay passed in each configuration. |
| PERF-01 | All four workloads at L=1 and L=2 reached 9,216 captures per ingress and 9,216 transfers per egress. Zero measured blocked captures or ready-idle egress edges. Full frame/byte totals matched through drain. |
| R01 | Trial mapping uses Nangate45 typical, 10 ns clock, 2 ns max data I/O, 0.2 ns min I/O, 0.10 ns uncertainty, and the existing reset envelope. Setup and path coverage determine acceptance. |
| Independent binding | Public command returned nonzero NOT_RUN before TM20 binding. |
| Hosted | Draft PR #56 requests full CI. [PR](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) |

| PERF-01 workload | Frames per port through drain | Bytes per port through drain | Window bytes, ingress / egress |
| --- | ---: | ---: | ---: |
| 60 B | 1,408 | 84,480 | 69,120 / 69,120 |
| 65 B | 1,252 | 81,380 | 66,560 / 66,560 |
| 1,536 B | 59 | 90,624 | 73,728 / 73,728 |
| Mixed | 182 | 90,184 | 73,181 / 73,165 |

Measurement uses edges 2,048–11,263 inclusive and the aligned fixed
permutation. The mixed input and output windows cross different frame
boundaries. Peak per-ingress capture, staging and status occupancy over
the workloads was 1, 3 and 2. Peak assigned physical cells were 108.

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
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $(git rev-parse HEAD)"
```

[Production source order and transitive headers](../../dv/designer/ingress_sources.py)
and [tool locks](../../tools/dependencies.json) identify the inputs.
Run manifests retain source digests, tool versions, parameters, commands and
details. Hosted designer jobs publish the manifests, simulator logs, and
mapped path reports as CI artifacts.

## Open items

- R01 acceptance and exact-head hosted CI remain pending. Primary uses the
  replaceable SRAM boundary. Its 524,288 payload bits and internal macro
  timing and area are outside the map. Small maps all 8,192 payload bits.
- Use pre-edge raw actions and post-edge settled state per the
  [observation contract](../spec/ingress.md#passive-observation).
  `tm_packet_datapath_with_store.datapath` exposes the untagged RAM pins,
  `rx.g_ingress[*].lane` exposes capture, staging and status actions, and
  `pooled.system` and `pooled.pools` expose actual downstream commits and
  return lanes. Status publication and cleanup completion use the stored
  status slot even after descriptor reuse.
- Capture declines full exchange. Staging permits exchange with an accepted
  local write. The old granted prefix write commits on a coincident abort.
  Cleanup completes on the last reclaim or the first zero-cell grant.
- Raw reset release, CSR storage and counters remain later integration stages.
