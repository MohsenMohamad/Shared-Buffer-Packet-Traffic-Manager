# TM18 detector qualification

The original 37 component and 12 storage detector cases remain registered.
Each negative checks the name and edge in SV. The final registered
campaign passed the TM18 detector cases and archived their clean and
mutated observations. [Execution record](execution.md)

| Family | Executed witness or negative | Coverage evidence or TM20 boundary |
| --- | --- | --- |
| Sample/trigger | Missing, duplicate and mixed-edge samples. Removed rank detector must reveal qualification failure. | The missing aligned abort trigger and the missing packet trigger have separate negative cases. |
| Capture and order | Illegal bypass, wrong prefix, wrong cursor, duplicate rank, both full capture choices and seven sealed full-stage choices per profile. Remote-write phantom exchange and missing partial service alarm at the seeded edge. | Both profiles met the live capacity and status obligations. |
| Admission and resource | Dynamic U=10 and U=9 with old H=0. Last descriptor with same-edge return, one cell with early reject and later grant. | Joint reason, rank, resource and return-mask coverage passed both profiles. |
| Write/publication | Byte, predecessor link, mark, early publication and phantom grant negatives. Both abort-prefix write choices. Four primary and three small witnesses return every physical lane. Omitting a return hits SETTLED_POOL and duplicating the descriptor hits RETURN_OWNER on the same edge. Bypassing the old singleton and corrupting the TX successor each alarm on the actual overlap edge. | Append and capture commitment detectors are listed below. Every registered overlap is credited. |
| Status capacity | Sealed full exchange and full hold at wrap. Premature insertion and phantom ready-write hit STATUS_INSERT and STATUS_COMPLETE at the seeded edge. | Both profiles pass the live status cross and retain the sealed capacity checks. |
| Cleanup | Isolated legal and immediate neighbors, arrivals after and before the next grant, four-mark immediate failure. Limit 2 legal and limit 4 first failure at deadline. | The lifetime cross passed. Phantom, early, delayed and duplicate reclaim or release are checked below. |
| Wrong model delta | Suppress the model's accepted retirement credit while keeping all sampled actions intact. Require SETTLED_POOL at the same edge. | Independent lost-chain and early abort-credit model faults are checked below. |
| Storage | At both latencies on both profiles, wrong due slot, omitted eligible final, and stale prefetch capture. | TM20 binds the audited monitors to production read issue and slot operations. |
| End-to-end | Real two-egress interleaving, repeated tag and descriptor reuse, partial keeps, maximum frame and dirty reset. Faults cover early/missing binding, same-queue reorder, wrong binding payload, wrong metadata/destination/data, duplication, hold loss, early/missing last, early reuse, omitted tail and stale output. | TM20 qualifies the production observer adapters and composed hazards. |
| Shutdown | Nonempty component shutdown and missing end-to-end output detected at the first drain check. | Every registered reset-phase reuse obligation passed with the checked lifetimes. |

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

The legal one- and two-cell terminal deferral fixtures and all four drain
orders passed, including reset while waiting for TLAST. The ownership and
lifecycle negatives below passed with their clean neighbors.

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
