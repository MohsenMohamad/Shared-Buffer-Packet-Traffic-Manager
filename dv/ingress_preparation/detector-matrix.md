# TM18 detector qualification

The original 37 component and 12 storage detector cases remain registered.
Each negative checks the name and edge in SV. Archive clean and mutated
observations under the registered preparation result.

| Family | Executed witness or negative | Remaining qualification |
| --- | --- | --- |
| Sample/trigger | Missing, duplicate and mixed-edge samples. Removed rank detector must reveal qualification failure. | Self-test additional missing trigger predicates in each optional sub-suite. |
| Capture and order | Illegal bypass, wrong prefix, wrong cursor, duplicate rank, both full capture choices and seven sealed full-stage choices per profile. Remote-write phantom exchange and missing partial service alarm at the seeded edge. | All live capacity and status crosses are credited in the checkpoint. |
| Admission and resource | Dynamic U=10 and U=9 with old H=0. Last descriptor with same-edge return, one cell with early reject and later grant. | Complete reason, rank, resource and return mask coverage with targeted constrained-random replay. |
| Write/publication | Byte, predecessor link, mark, early publication and phantom grant negatives. Both abort-prefix write choices. Four primary and three small witnesses return every physical lane. Omitting a return hits SETTLED_POOL and duplicating the descriptor hits RETURN_OWNER on the same edge. Bypassing the old singleton and corrupting the TX successor each alarm on the actual overlap edge. | Append and capture commitment detectors are listed below. Every registered overlap is credited. |
| Status capacity | Sealed full exchange and full hold at wrap. Premature insertion and phantom ready-write hit STATUS_INSERT and STATUS_COMPLETE at the seeded edge. | Both profiles pass the live status cross and retain the sealed capacity checks. |
| Cleanup | Isolated legal and immediate neighbors, arrivals after and before the next grant, four-mark immediate failure. Limit 2 legal and limit 4 first failure at deadline. | Full error phase/assigned prefix/drain/completion cross, phantom cleanup and every early or late physical release. |
| Wrong model delta | Suppress the model's accepted retirement credit while keeping all sampled actions intact. Require SETTLED_POOL at the same edge. | Additional independent crosschecks for chain count and abort-credit mutations. |
| Storage | At both latencies on both profiles, wrong due slot, omitted eligible final, and stale prefetch capture. | Retain production slot and read arbitration qualification through audited TM20 monitors. |
| End-to-end | Real two-egress interleaving, repeated tag and descriptor reuse, partial keeps, maximum frame and dirty reset. Faults cover early/missing binding, same-queue reorder, wrong binding payload, wrong metadata/destination/data, duplication, hold loss, early/missing last, early reuse, omitted tail and stale output. | Qualification of production observer adapters and the composed hazard covers. |
| Shutdown | Nonempty component shutdown and missing end-to-end output detected at the first drain check. | Exercise other lifecycle phase cancellations at full mandatory coverage. |

The deterministic storage regression supplies its RAM preload at the
downstream boundary. Earlier ingress bytes exist only as the independent
content reference. It contributes no ingress write-timing credit.

## Lifecycle audit additions

Each clean witness samples legal ingress offers through the independent
fixture and drains. Negative cases preserve the raw observation at the
first distinguishable edge. The wrong-delta case changes only the
independent checker's cleanup accounting.

| Fault | First detector and edge | Clean small-profile neighbor |
| --- | --- | --- |
| Capture applied as early service | `SERVICE`, 5 | First-word commit |
| Scheduled service suppressed | `SERVICE`, 6 | First-word commit |
| Eligible RAM command omitted | `WRITE_PRESENCE`, 14 | First-word commit |
| Append injected on the first cell | `LINK_PRESENCE`, 14 | First-word commit |
| Real successor append omitted | `LINK_PRESENCE`, 34 | Second-word commit |
| Cleanup grant on the abort-mark edge | `CLEANUP_GRANT`, 26 | First-word commit |
| Terminal cleanup credit suppressed | `CLEANUP_ACTION`, 27 | First-word commit |
| Terminal cleanup return repeated | `CLEANUP_ACTION`, 28 | First-word commit |
| Nonterminal physical reclaim treated as credit release | `SETTLED_POOL`, 35 | Second-word commit |
| Aligned competitor suppressed so a required trigger is absent | `MISSING_TRIGGER`, 26 | First-word commit with an aligned competitor |

Later audit fixtures check legal one- and two-cell terminal deferral and
separately check all four drain orders, including reset while waiting
for TLAST. Qualification for outstanding live ownership and lifecycle
faults stays open until their first-edge negative and a clean neighbor
both pass.


## Additional cleanup and cancellation checks

| Fault | First detector and edge | Clean small-profile neighbor |
| --- | --- | --- |
| Physical reclaim without abort work | `CLEANUP_ACTION`, 14 | First-word commit |
| Physical reclaim on the abort mark | `CLEANUP_ACTION`, 26 | First-word commit |
| Physical reclaim delayed past the granted edge | `CLEANUP_ACTION`, 35 | Second-word commit |
| Pool release omitted with the cleanup action intact | `CLEANUP_POOL_RETURN`, 27 | First-word commit |
| Aborted staging left valid | `ABORT_MARK`, 26 | First-word commit |
| Terminal release deferred twice | `CLEANUP_ACTION`, 18 | Single permitted deferral with one assigned cell |
| Checker loses its last old chain entry | `CLEANUP_LINK`, 35 | Second-word commit |
| Ingress write selects a physical cell retired on the same edge | `CELL_OLD_FREE`, 37 | Pending publication and retirement of a different old owner |
