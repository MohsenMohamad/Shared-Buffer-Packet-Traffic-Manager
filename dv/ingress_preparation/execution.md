# TM18 execution record

**PREPARATION HOLD.** The published preparation campaign covers a new
input-derived packet scoreboard, the FMT-06 simulation/formal split,
independent signal roles, and additional directed coverage and detectors.
The expanded SV registry reports exact mandatory gaps and fails the
coverage cases while any required category is missing. Production is NOT_RUN.

The baseline remains the 167-case hosted run
[49835800841](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49835800841)
at head `2f0bf1940ce116c3a60d2ee848b91a3339cba3da`.
It contains 80 continuous component runs with all five workloads, eight
seeds per profile, 4,096 or more active edges and complete drain, plus
ten cold replays. The original [archive](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49835800841/artifacts/17017698681)
and input identities are preserved.

## New checked evidence

- The new scoped local directed run `tm18-fixture-20261216T195445857701Z`
  passed 118 cases. Primary and small swept 1,477 and 133 legal ingress
  lengths, respectively. The passive-control reproduction compared 1,092
  raw observations exactly against the active run in SV.
- Both end-to-end profiles delivered six independently checked packets
  with one reset cancellation per clean fixture. Their negatives covered
  first publication/binding, ordering, routing, bytes, held offers,
  early/missing last, early reuse, stale output and shutdown.
- Limit 2 now drains. Limit 4 with future arrivals alarms
  `CLEANUP_BOUND` on edge 10. The established same-edge contender pair
  alarms `CLEANUP_ACTION` on edge 7. The legacy failure trace with limit 2
  is retained and documented in [bugs](../../docs/bugs.md).
- Both full capture choices reached their actual handshakes on both
  profiles. Primary reached status occupancy eight, full exchange with
  an ordered pop, and two independent status readiness writes.
- Live resource witnesses reached U=10/U=9, the last old descriptor and
  the last old cell with actual same-edge returns. The component wrong
  retirement delta reached its settled-pool detector.
- Scoped doctor and candidate NOT_RUN remain registered. All final hosted
  results and the verified archive are indexed by the draft PR.

The pinned 225-case follow-on at `252a88a8bb50a8a62fb200735024bd0ecc3adaea`
and [its archive](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49892669513/artifacts/17042973823)
are retained. The expanded SV registry retains its subset requirements,
reports D, R, R minus D and union separately, and emits exact missing
identities in JSON Lines. The new workload adds the same eight seeds and
a seed-17 replay per profile. Its initial exact cold replays passed.

Sealed capacity appraisal covers seven old-stage alternatives, full
status exchange and full status hold, plus four first-edge faults per
profile. Primary's five simultaneous physical returns pass at edge 52
for four write/publication combinations. Small's three pass at edge 36
for three combinations. Missing/duplicate return faults fire on those
same edges. Both profiles compare 21 active/passive physical sink
observations, including asynchronous reset. The extracted pool and
memory responders also support checked old-head publication/pop and
distinct simultaneous link actions. Exact-head outcomes and artifacts
are indexed by the draft PR.

## Coverage-directed checkpoint

The [audit](coverage-audit.md) describes the registry corrections, legal
witnesses, supplemental seeds and current gaps. The previous complete hosted
campaign [49981101488](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49981101488)
remains the 256-case reference. The new checkpoint used focused local runs and SV replay of the archived observations.

## Focused closure

The SV gate passed all 296 directed, 350 independent-random and 1,017
combined primary obligations and all 249 directed, 223 independent-random
and 674 combined small obligations. The [coverage ledger](coverage-checkpoint.jsonl)
records the required, observed and missing counts per family and category.
The archived 256-case cohort and supplemental inputs were replayed from raw
observations. All three initially forfeited hits were recovered with legal
witnesses under the tightened sampling predicates.

The responder bindings passed active/passive equivalence at both profiles
and RAM latencies. The [detector matrix](detector-matrix.md) lists the verified
first-edge negatives and their clean neighbors. The final registered local
and hosted campaign results are tracked in draft PR #55.

The [scope revision](scope-revision.md) moves the 160 continuous
storage-connected preparation runs and composed TX hazards to TM20.
Directed storage at both profiles and latencies stays in TM18. The
[qualification plan](qualification-plan.md) freezes production composition,
workload budgets and all-futures cleanup proof responsibilities.
