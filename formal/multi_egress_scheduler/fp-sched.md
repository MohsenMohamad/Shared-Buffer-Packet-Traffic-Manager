# FP-SCHED plan

| Property family | Safety assertion | Reachable cover |
| --- | --- | --- |
| Grant and FIFO | At most one pop per physical egress. Binding and capture use the complete eligible old head. Publication affects only merged state. | Head visibility, last pop and replacement, hole/wrap, all egresses pop |
| Visit and deficit | Add one quantum per new visit, zero on true emptiness, subtract byte length on bind, preserve parked credit and strict peer state. Widen before checking the 13-bit bound. | New and retained misses, save/resume plus miss, multiple parked, singleton replacement |
| Shaper | Each enabled old balance must fit. Each binding debits exactly once per enabled bucket before widened saturating refill. | One LSB below, equals/over, independent limits, full-slot refill, carry into saturation |
| Binding and ownership | Use old slots and remainder. Capture and promote in FIFO order, forbid displacement and same-edge post-promotion emit, preserve other lanes. | 17→16, two occupied slots, accepted final with simultaneous capture, stalled final and strict arrivals |
| Idle lifecycle | Legal idle RUN transitions and policy writes preserve each cursor. Hardware reset clears each cursor. | Nonzero cursors with all six mode changes and a RUN-only restart |
| Same-edge retirement and binding | Capture once at an actual destination when binding coincides with the old final. The new owner settles active with next empty and can first emit on the following edge if ready. | Same-edge handoff and following-edge accept using the implementation's physical placement |
| Reset | Local assertion suppresses presence and clears policy, owner and slot state. Initialization and RUN precede work. | Reset with parked visit, full slots or queued work, followed by descriptor reuse |

Assume a legal scalar publication from a pre-edge-free descriptor, bounded
legal record fields, stable TX offers, accepts only for an active frame and
legal initialization and RUN requests. Abstract FIFO/owner and TX-caller state
must constrain only legal interface events. Do not assume queue emptiness,
progress, advance of sink or absence of concurrent events in safety. Use
the local-reset contract, including at least two sampled asserted edges.

Start with production small geometry and symbolic classes/lengths. If needed,
decompose token arithmetic and scheduler state at assume/guarantee interfaces,
link each assumption to its caller proof and list omitted configurations.
Recheck profile-dependent widths and physical-lane isolation on primary.
For bounded progress, separately assume persistent backlog, enabled token
availability, finite sink stalls and recurring lower-group opportunities
under strict arbitration. Count those opportunities, not wall-clock cycles.
Report bounded and unbounded results separately.

## Production scope

The small profile uses two physical egresses and four classes per egress.
The composed harness instantiates the scheduler and cached queues with full
length, rate, capacity and quantum fields. Its independent history tracks
cursor and current visits. The harness samples actual park, quantum, debit,
charge, selection and frame-slot controls. Safety admits arbitrary sink
stalls and concurrent egresses.

| Unbounded job | Obligation and producer premises |
| --- | --- |
| `visit-prove` | Strict and RR selection, current/parked DRR history, stable cursor, one quantum per new visit, debit, merged-empty reset and widened credit limits. The compact queue proof provides old-head persistence, legal binding and post-pop visibility. The charge and integration jobs check the actual window, selection, visit and merged-empty wiring. |
| `bucket-prove` and `charge-prove` | Widened saturating recurrence, fill at RUN start, conditional subtraction and eligible queue and port charges. The actual core proves that the selected head fits both enabled pre-edge balances and supplies the debit length and RUN controls. |
| `slot-prove` | Both banks' ownership, complete capture, lookahead window, early-bind exclusion, retirement and promotion. The charge and integration jobs prove actual binding reaches the slot only in its old-state window. Publication bounds and the queue metadata proof supply legal lengths. |
| `ownership-prove` | For any descriptor, each publication creates one live owner, binding moves ownership from queue to slot, and final acceptance retires it. The producer's old-head and route guarantees give at most one committed pop for that descriptor. A legal publication uses a pre-edge-free descriptor. |
| `lane0-prove`, `lane1-prove` | Two copies of the real scheduler core drive independent peer inputs with equal focused-lane inputs. The focused lane receives identical local publications while the peer publication can differ. The checks include visit and bucket state, owners, both physical banks and committed bindings. |
| `integration-prove` | Actual queue and core wiring, RUN-gated scalar publication, old-head binding and dispatch, fixed range and class routing, reset and RUN-low presence. The same job elaborates all four egresses on primary. |

The compact `FP-QUEUE` and `FP-ORDER` preservation proofs cover the same
two-egress, eight-queue and eight-descriptor production implementation.
Their producer guarantees cover queued membership, head and link ordering,
depth, routing and every bit of compact metadata. They assume a publication
uses a pre-edge-free descriptor. The scheduler ownership proof carries that
caller premise through TX retirement. These queue proofs are archived in the
[hosted compact queue run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48522914978/artifacts/16397861127).

Slot assumptions apply at the committing edge. Induction from local reset
equates the abstract and physical old slot views before the charge and
integration guarantees apply to the new commit. Queue and slot ownership
likewise transfer only on an old-head binding. Legal RUN disable is idle
and permits reconfiguration after both queued and bound ownership drain.

| Other jobs | Scope |
| --- | --- |
| `prove-pdr`, `prove`, `bmc` | Composed ABC PDR safety, Z3 safety and Z3 depth-24 BMC. Each uses the CLI ceiling of 3,600 seconds. The original 360-second attempts and the extended attempts retain their outcomes and logs. |
| `parked-bmc` | Concrete legal inputs for the small cursor regression. Original lane-0 cursor failed at step 33. The repaired 36-step run passes. |
| `cover` | Symbolic witnesses for concurrent dispatch, singleton replacement, miss then dispatch, park/resume, dual charge, strict fallback, 17→16, retire/bind, full-slot refill and reset/restart. |
| `cover-park`, `cover-slots` | Bounded legal callers drive the park and slot boundaries. Separate legal BMC jobs check the same scopes. |
| `mutation-*` | The named assertions detect wrong visit, early successor, bad debit and repeated park. |

`SCHEDULER_FORMAL_MODE=partitioned tools/qualify_scheduler.sh "$RTL_SHA" small`
runs the unbounded partitions. `SCHEDULER_FORMAL_MODE=integration-prove`
also accepts the primary profile. The full hosted workflow accepts
`scheduler_safety=partitioned` for confirmation with the unbounded
partitions and symbolic covers. Its composed route preserves the three
extended-budget attempts. Conditional service requires persistent
backlog, eligible credit, sink progress and recurring non-strict
opportunities. The live simulations check finite-window service under those
conditions. Stream throughput remains an integration task.
