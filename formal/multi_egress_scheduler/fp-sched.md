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

Qualify properties with wrong visit, early successor and incorrect debit
mutations, plus legal cover witnesses. Bind to actual control and settled
observations when candidate RTL exists. Production proof status is NOT_RUN.
