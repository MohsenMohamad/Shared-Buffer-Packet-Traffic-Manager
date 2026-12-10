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

The small profile has two physical egresses and four classes per egress. The
harness instantiates the composed scheduler and cached queues with all length,
rate, capacity and quantum fields. It tracks disjoint caller cell allocations
until acceptance of frame-final and forbids pre-edge reuse. Configuration is
stable through each RUN epoch. The sink is unconstrained for safety, with no
assumption that any lane advances. Both lanes' selections, credits and owners
are checked against their own candidate-eligible heads and old state.

| Task | Scope and result |
| --- | --- |
| `prove-pdr`, `prove`, `bmc` | Repaired composed scheduler. ABC PDR and smtbmc Z3 each get 3,600 seconds. The original 360-second hosted SMT attempts timed out. |
| `parked-bmc` | Concrete legal small-profile inputs. Original lane 0 cursor assertion failed at step 33. The repaired 36-step BMC passed. |
| `bucket-prove` | Unbounded recurrence under legal configuration and eligible charge. The composed caller proof remains open. |
| `cover` | Symbolic covers reached concurrent dispatch, singleton replacement, miss then dispatch, dual charge, strict fallback and 17→16 before timeout. |
| `cover-park` | Bounded legal input sequence reaches park/resume at step 25. |
| `cover-slots` | Bounded legal input sequence reaches retire/bind, refill while full and reset/restart at steps 14, 18 and 24. |
| `mutation-*` | Named bounded counterexamples on disposable wrong-visit, early-successor, bad-debit and repeated-park copies. |

The repaired harness samples actual `current_valid`, `new_park`, quantum,
deficit debit and bucket charge controls. Its expected cursor and current
qualification are maintained from independent history. The normal cover and
proof tasks keep both production lanes and four classes per lane.

Use `make multi-egress-scheduler-formal` in the isolated combined tree with
`--candidate-sha` and `--dv-sha` in `RUN_ARGS`. Select the reduced tasks explicitly
with `--formal-mode`. The composed base stalled while solving reachable states
containing symbolic FIFO metadata, visit state and fixed-point balances.
No fairness or progress property is asserted. A progress task would require
eligible credit, an advancing sink and recurring opportunities outside strict
service.
