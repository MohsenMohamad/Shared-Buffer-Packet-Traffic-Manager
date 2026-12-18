# TM18 execution record

**PREPARATION PASS.** All 368 registered cases passed locally and on GitHub
at `414fd20363c8972cbc57c5adbf9ef0cf08e5b5ba`.
Production qualification remains `NOT_RUN`. The unbound candidate check
returns exit status `64`.

| Profile | Directed required hits | Independent random required hits | Combined required hits | Missing D/R/C |
| --- | ---: | ---: | ---: | ---: |
| Primary | 296/296 | 350/350 | 1,017/1,017 | 0/0/0 |
| Small | 249/249 | 223/223 | 674/674 | 0/0/0 |

| Profile | All directed hits | All random hits | Random increment (R minus D) | All combined hits |
| --- | ---: | ---: | ---: | ---: |
| Primary | 1,026 | 843 | 15 | 1,041 |
| Small | 685 | 639 | 11 | 696 |

## Final registered campaign

`make multi-egress-ingress-preparation` passed with both profiles, the full
registered seed sets and cold replays. The scoped doctor remained in the
registry. Both campaigns retained all 256 prior
case identities. Both SV coverage reports and all 282 hashed observations
matched byte for byte. All 108 preserved workload and replay hashes matched
the earlier archive. The hosted checkout `46acedf75fc1a70fc19feb15e3668769f4c9d3fb`
merged the verified head with the pinned base and recorded 59 verified DV
source hashes. [Hosted workflow](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50229218380) · [Verified ingress archive](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50229218380/artifacts/17197323789)

Pool and link/RAM responders passed active/passive equivalence at both
profiles and L=1/2. The physical sink passed the same comparison on both
profiles. [Detector matrix](detector-matrix.md) · [TM20 binding and substitution](qualification-plan.md#production-binding-and-substitution)

## Focused replay before the final campaign

The coverage audit replayed positive observations from the 256-case hosted
campaign alongside supplemental inputs. All three hits lost to sampling
corrections were earned again through legal witnesses. This replay closed
the registry and preceded the fresh 368-case registered runs. [Coverage audit](coverage-audit.md) · [Per-family ledger](coverage-checkpoint.jsonl) · [256-case workflow](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49981101488) · [256-case archive](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49981101488/artifacts/17083995189)

## Earlier qualification evidence

The 167-case hosted baseline at `2f0bf1940ce116c3a60d2ee848b91a3339cba3da`
covered 80 continuous component runs across five workloads and eight seeds
per profile, with at least 4,096 active edges, full drain and ten cold replays.
The original archive and input identities are preserved.
[167-case workflow](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49835800841) · [167-case archive](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49835800841/artifacts/17017698681)

- The scoped local directed run `tm18-fixture-20261216T195445857701Z`
  passed 118 cases. Primary and small swept 1,477 and 133 legal ingress
  lengths, respectively. The passive-control reproduction compared 1,092
  raw observations exactly against the active run in SV.
- Both end-to-end profiles delivered six independently checked packets
  with one reset cancellation per clean fixture. Their negatives covered
  first publication/binding, ordering, routing, bytes, held offers,
  early/missing last, early reuse, stale output and shutdown.
- Limit 2 drained. Limit 4 with future arrivals alarms
  `CLEANUP_BOUND` on edge 10. The established same-edge contender pair
  alarms `CLEANUP_ACTION` on edge 7. The legacy failure trace with limit 2
  is retained and documented in [bugs](../../docs/bugs.md).
- Both full capture choices reached their actual handshakes on both
  profiles. Primary reached status occupancy eight, full exchange with
  an ordered pop, and two independent status readiness writes.
- Live resource witnesses reached U=10/U=9, the last old descriptor and
  the last old cell with actual same-edge returns. The component wrong
  retirement delta reached its settled-pool detector.

The pinned 225-case follow-on at `252a88a8bb50a8a62fb200735024bd0ecc3adaea`
and [its archive](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49892669513/artifacts/17042973823)
added the eight-seed `closure_hazards` workload and seed-17 replay per
profile. Its initial exact cold replays passed. The SV registry reports D, R, R minus D and union
separately and records exact missing identities in JSON Lines.

Sealed capacity appraisal covers seven old-stage alternatives, full
status exchange and full status hold, plus four first-edge faults per
profile. Primary's five simultaneous physical returns pass at edge 52
for four write/publication combinations. Small's three pass at edge 36
for three combinations. Missing/duplicate return faults fire on those
same edges. Both profiles compare 21 active/passive physical sink
observations, including asynchronous reset. The extracted pool and
memory responders also checked old-head publication/pop and distinct
simultaneous link actions.

The approved scope revision keeps directed storage at both profiles and
latencies in TM18. It assigns the 160 continuous storage-connected runs,
composed TX hazards and all-futures FMT-06 to TM20. [Scope revision](scope-revision.md)
