# Memory and TX preparation

| Config | Directed frozen crosses | Random-only bins | Combined frozen crosses | Directed event faults | Local wall |
| --- | ---: | ---: | ---: | ---: | ---: |
| Primary L=1 | 112/118 | 47/47 | 118/118 | 29/29 | 176.9 s |
| Primary L=2 | 117/122 | 47/47 | 122/122 | 29/29 | 180.8 s |
| Small L=1 | 62/66 | 39/39 | 66/66 | 28/28 | 174.5 s |
| Small L=2 | 67/70 | 39/39 | 70/70 | 28/28 | 175.1 s |

**PREPARATION PASS.** The 160 continuous runs each exercised 4,099–5,513 RUN-active edges plus drain.
The complete local command took 707.9 seconds with three jobs, including builds and replay.
All 20 cold seed-17 replays matched in SV. The independent random-only gate adds 47 bins
per primary latency and 39 per small latency. All 18 directed reset/reuse bins passed per
configuration. The serializer, transport and shutdown cases passed.

| Workload | Runs | RUN edges | Arrived frames | Completed | Reset canceled | Delivered bytes | Released cells | Canceled reads |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Mixed | 32 | 148,178 | 6,176 | 6,176 | 0 | 1,661,644 | 28,904 | 0 |
| Saturated | 32 | 149,689 | 4,358 | 4,358 | 0 | 1,610,574 | 27,514 | 0 |
| Single-egress | 32 | 135,208 | 3,597 | 3,597 | 0 | 801,370 | 14,233 | 0 |
| Sparse | 32 | 131,835 | 614 | 614 | 0 | 262,080 | 4,374 | 0 |
| Reset-focused | 32 | 140,813 | 16,464 | 6,114 | 10,350 | 1,163,426 | 20,262 | 1,509 |

Mixed overlaps live egress traffic. Saturated reaches six slots and simultaneous returns.
Single-egress selects every physical lane across seeds. Sparse reaches no-request gaps and
idle RUN transitions. Reset-focused cancels live reads and reuses IDs/tags with changed bytes.
Artifacts keep per-seed lane, class, length and stall distributions and native covergroup data.

| Plant | First detector | Qualified |
| --- | --- | ---: |
| Valid-byte change at RAM pins | `RAM_WRITE_BYTE` | 4/4 |
| Address change at RAM pins | `RAM_WRITE_ADDRESS` | 4/4 |
| Reassignment of a live cell | `WRITE_LIFETIME` | 4/4 |

Clean mixed seed 17 and its exact cold replay exercised next-legal-edge reuse in each
configuration. The candidate command returned NOT_RUN and exited nonzero.

## Commands

```sh
make doctor
make multi-egress-memory-tx-preparation JOBS=3 RUN_ARGS='--installation /workspace/Shared-Buffer-Packet-Traffic-Manager'
make multi-egress-memory-tx-candidate
```

Doctor, repository and light checks passed using the public preparation projection.
The full hosted workflow and its artifacts are linked in the PR.

## Open items

Production binding, storage composition and FP-TX proofs. The frozen production seed and
stress plan remains the base tier.

## Independence evidence

The earlier local light failure capture pins its source to the freeze commit.
The original scanner opens registered formal sources and their includes.
The transcript delivered the test identity and passing result to the
preparation owner. Its file-open list and the scanner's internal text are
unavailable in the retained evidence. The failure disposition and narrowed
rerun are recorded in [bugs.md](../../docs/bugs.md). The scan followed the
freeze and preceded the commit that added UVM. Git records identical frozen
model, coverage-plan and FP-TX blobs through that commit. Its witness diff
contains the small full-slot correction. The 16-beat pre-edge binding
window lets the 17-beat 129-byte owner accept one beat before a 192-byte
successor binds. Both owners still hold three cells at that point.
[Binding contract](../../docs/spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping)

[Original execution](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48874738767)
