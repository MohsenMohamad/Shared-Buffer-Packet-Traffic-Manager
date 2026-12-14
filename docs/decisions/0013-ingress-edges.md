# 0013 Ingress edge choices

**Proposed.** Approve or amend A, B and C in the
[ingress contract](../spec/ingress.md) before freezing expectations.
The cases below compare permissible interpretations of the earlier prose.
Component preconditions describe interface capacity, without claiming each
local occupancy is reachable under the composed traffic and grant bounds.

## A. Capture and service

[Streams and framing](../spec/multi-egress-traffic-manager.md#streams-and-framing)
and IF-02 require registered visibility. [Beat service](../spec/multi-egress-traffic-manager.md#datapath-and-ordered-events)
allows simultaneous capture and service but gives no exact ready equation.

| Offered trace on an active input | Competing observations at t | Recommendation |
| --- | --- | --- |
| Two old beats A,B, drain can pop A, source holds C | Exchange leaves B,C. Ready low leaves B in the FIFO and C held by the source. | Permit both. Without a guaranteed pop only ready low is legal. |
| One old eligible beat A, source offers B after a gap | A discretionary stall can defer A or B. Immediate service and ready capture B while consuming A. | Require both operations. An earlier gap buys no extra stall. |

A avoids requiring a long full-FIFO pop-to-ready path. Exchange can save
one capture edge. Both choices must meet the same integrated rate.
A source-held header is never a decision until captured and serviced.

## B. Space for a header

[DROP eligibility](../spec/multi-egress-traffic-manager.md#admission-and-conservation)
and ADM-06 require a decision at eligible service. The old structural
qualifier leaves open whether *every* header needs a free staging slot.
Take four occupied completed slots, no local write pop, status space and
no drain or cleanup.

| Old head at t | Uniform space gate | Proposed use-based gate |
| --- | --- | --- |
| Legal header lacking a descriptor, with one returned on t | Hold. With room next edge it could grant. | Reject NO_DESCRIPTOR at t and drain. The return cannot rescue it. |
| Fitting header with malformed first keep | Hold until space. | Grant and mark at t. No assembly slot consumed. |

A fitting well-framed header holds in both cases unless space opens.
Preserve optional staging exchange. B adds a same-edge dependency from
prefix classification to service for full staging. Measure it with the
real ready and allocation paths. Never pipeline the admission batch to
resolve this choice.

## C. Initial priority and cleanup cadence

[Ordered events](../spec/multi-egress-traffic-manager.md#datapath-and-ordered-events)
requires rotating arbitration and bounds cleanup. It does not fix the
first write or cleanup tie after reset, or require every available cleanup
edge to be used.

| Trace | Competing observations | Recommendation |
| --- | --- | --- |
| First complete heads at 0 and 1 after reset | Starting at 1 reverses write and potentially publication order. | Start at 0. Retain the cursor over idle RUN changes. |
| First simultaneous zero-cell marks on 0 and 1 at m | Starting at 1 or waiting until m+2 could still meet both deadlines. | Grant 0 at m+1, then 1 at m+2. Advance even without a physical return. |
| Sole pending context with one assigned cell reclaimed at m+1 | Finish at m+1 or release separately. An unqualified release could collide with another owner's grant. | Allow done with that return or on its next grant within the original deadline. |

C removes discretionary grant bubbles and fixes tie order. It leaves
last-return completion overlap available and preserves both published
deadlines. Measure the independent lookup-to-next-head path.

## Existing answers

- **Abort/write collision.** [Cell write](../spec/multi-egress-traffic-manager.md#datapath-and-ordered-events)
  and FMT-02 permit a granted old prefix to complete. With one prior
  address and a second granted when a suffix fails, cancellation leaves
  k=1. Commitment appends the second and gives k=2. Both are legal.
  The grant advances rotation. Neither permits an orphan allocation or
  a write of offending bytes. A different frame's grant is unaffected.
- **Cleanup before external TLAST.** [Framing](../spec/multi-egress-traffic-manager.md#streams-and-framing)
  and FMT-06 allow a zero-cell abort to complete at m+1 with no further
  input. It must complete by m+4 even if TLAST never arrives. Conversely
  an offending TLAST at m can end drain immediately while cleanup is still
  pending. Block only the next header's service until both finish.
- **Admission and publication.** [DROP](0012-drop-only-admission.md) and
  [queue visibility](../spec/multi-egress-interfaces.md#queue-and-binding-records)
  already fix the decision, final-write and selection edges. Keep the
  [architecture freeze](0010-multi-egress-queue-control.md) open.
