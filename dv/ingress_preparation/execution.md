# TM18 execution record

**PREPARATION HOLD.** The final preparation campaign covers a new
input-derived packet scoreboard, the FMT-06 simulation/formal split,
independent signal roles, and additional directed coverage and detectors.
The complete mandatory cross registry and closure remain open.
Production is NOT_RUN.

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

The SV component replayer distinguishes D, R, R minus D, and D union R.
The initial executable component denominator is 14 directed on primary,
12 on small, and three random-required plus one combined on each profile.
This is the measured subset, with exact cross counts in the archive.

## Remaining obligations

| Requirement | Evidence | Technical blocker | Smallest remaining action |
| --- | --- | --- | --- |
| ADM-PREFIX, DYN-SHARED | Real scarcity, legal floors and checked observations | Full old/prefix resource and dynamic cross sets still need reachability classification | Add per-bin legal prehistories and targeted randomized closure for each remaining reachable row |
| CAP-STAGE-STATUS | Full capture choices and primary full status exchange | Live geometry bounds staging below four. Other status wrap/phase combinations remain open | Qualify abstract full staging choices and cover or prove remaining ring states |
| FMT-LIFETIME | Both prefix choices, e7/e10 deferral detectors, and sampled drain joins | Remaining abort-phase and reclaim/drain crosses need legal witnesses | Drive each remaining phase and force completed before/with/after drain |
| WRITE-PUBLISH-RETURN, ECN-CREDIT | Checked overlaps and pre-credit sampling | Full simultaneous return and actual ECN credit-change crosses are open | Align publication with each validated credit delta and force five primary returns |
| RESET-PHASE | Checked changed-byte reuse and dirty reset output | Full reset-phase × reused identity denominator is open | Observe each pending stage before reset and replay distinctive payload through the same IDs |
| Signal roles and detectors | Typed ingress/control/reset/retire agents, passive control and generic packet monitor | Reusable independent pool/link/RAM and physical sink agents, and further fault pairs, remain open | Split remaining caller roles and add missing/late/phantom negatives through observed pins |

The [scope revision](scope-revision.md) moves the 160 continuous
storage-connected preparation runs and composed TX hazards to TM20.
Directed storage at both profiles and latencies stays in TM18. The
[qualification plan](qualification-plan.md) freezes production composition,
workload budgets and all-futures cleanup proof responsibilities.
