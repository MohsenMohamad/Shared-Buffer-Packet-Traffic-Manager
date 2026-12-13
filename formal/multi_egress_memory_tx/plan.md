# FP-TX plan

Bind production controller ports and sampled commit controls under both
profiles and L=1/2. The independent adapter derives requesters from pre-edge
owners, unread cells and legal slot sets. It derives offer eligibility from
pre-edge active ownership, serializer position and buffered data. Finite
verification-only cell/address tokens may abstract payload for control proofs.
Keep complete payload and metadata for stability and selected data covers.

| Property family | Cover | Planned fault |
| --- | --- | --- |
| Six slots per egress, disjoint physical states, exact merged deltas | Full plus capture/return and other-port issue; I+C+R locally | Borrow same-edge retirement; reserve another egress's slot |
| MEM-08 one issue, rotation, gap retention and inclusive service bound | Initial tie, requester hole and wrap, idle RUN round trip | Wrong winner, reset cursor on gap, starve a requester |
| Fixed L route and live due gate | Distinct consecutive routes, hole, due capture across promotion | Swap equal-byte routes, capture early/late or on hole |
| MEM-09 same-edge eligible iff valid | Ready low at first capture visibility, cell handoff and promotion | Insert a one-edge offer bubble or bypass the capture edge |
| Stable complete offer under stall | Hold and accept a partial final beat | Alter held metadata, keep or unused data |
| Accepted-only exact returns and feedback | Concurrent high-lane return, cell retire and frame retire | Early/double return, lose high lane |
| Local reset cancels live issue and invalidates bindings/slots | Reset with live issue and stale RAM bus, restart on reused address | Capture canceled response, leave stale valid |

Start from the public local reset sequence with at least two asserted edges.
Check asynchronous gating in event-based simulation, and the sampled reset
pipeline in formal. Model legal scheduler and RX/link callers and one
untagged RAM word per due edge. Keep data on other edges unconstrained.
Use arbitrary ready in every safety proof, including MEM-08 and MEM-09.
For end-to-end progress, assume RUN remains on, no reset, finite supplied
work and readiness at least once within a stated finite interval per egress.
Document the interval and resulting bound before running a progress task.
Report reached covers, mutation counterexamples, assumptions, abstraction
and proof scope per configuration when bound.

Authority [FP-TX](../../docs/spec/formal.md),
[RAM and TX](../../docs/spec/payload-memory.md) and
[MEM-08 and MEM-09](../../verification/requirements.json).

The composed harness attaches the real scheduler, queues, links, TX and
store. Each reset epoch supplies one 65-byte frame per egress on disjoint
chains. The caller prewrites two cells per frame. Payload bytes vary with
symbolic data and address. Every sink can stall on every edge. This limits
the composed claim to first bindings and two-cell traffic.

The arbiter partition applies independent arbitrary requester masks. The slot
partition tracks six reservations in issue order and derives readiness and
retirement from that list and an arbitrary sink. Its payload and cell token
are one bit. The store partition uses the full profile address geometry and
one data bit. Its tracked address is symbolic and stable, and concurrent
read/write commands name distinct addresses. Local reset gates new commands.
The stored bit and already sampled RAM responses survive reset.
