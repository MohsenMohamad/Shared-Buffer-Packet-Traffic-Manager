# Fixture and checker independence

Reviewed the committed TM18 fixture, reference state and approved ingress
contract. The producer uses private protocol state. Scoreboards receive
sampled interfaces and have no handle to a driver or its expected data.

| Boundary | Independent checks |
| --- | --- |
| Admission | The producer accounts for the configured protected budget and compares the multiplied threshold before division. The oracle recomputes protected free credit from the admitted prefix and floors the widened quotient. Real owners produce the two- and four-cell cleanup limits and the U=9/U=10 dynamic pair. |
| FIFO and write eligibility | The oracle determines old service and write eligibility before accepting any optional actual exchange or cancellation. The live fixture takes a narrower staging choice. Sealed cases catch early pop, phantom write and wrong rotation. |
| Byte and frame order | The fixture generates wire words from its own packet data. The packet monitor reconstructs bytes and metadata from accepted ingress records. Queue and binding identities are checked before output. Repeated tags never locate owner state. |
| Lifetime and reset | The component fixture updates private pool counters. The oracle recomputes credit from descriptor lifetimes and physical cell ownership. New IDs are checked against old ownership before accepted retire or cleanup. The wrong retirement delta test leaves sampled pins intact and breaks only the checker accounting. The packet fixture cancels a held bound packet on reset and later uses the same descriptor/tag with new bytes. |
| Returns | The independent oracle distinguishes physical reclaim from descriptor and credit completion. ECN coverage applies only actual H changes. The exact same-edge descriptor and cell witnesses check no return bypass. |
| Deferral | Simulation factors only the known pending set and observed events. TM20 formal carries the guarantee for all legal future arrivals, input gaps, resources and sink stalls. |
| Storage | The fixed two-cell fixture supplies abstract RAM preload. Earlier observed ingress traffic is a content source and gives no ingress staging or write-timing credit. |

The final TM18 campaign qualified the capture and staging choices, ring
wrap with simultaneous completions, and the oracle-perturbation pairs.
The typed responder and sink monitors compared observations in active and
passive configurations. The passive peers sampled the interface through
the same monitors without a driver. TM20 audits the composed memory/TX
monitors at production bind. [Execution record](execution.md) · [TM20 plan](qualification-plan.md#production-binding-and-substitution)

At the published geometry, three good closures on a lane span at least
nine edge intervals. A short gap can follow a full-cell close only when
the frame ends with a partial tail. The next frame or full cell needs
eight service beats. While the completed-word queue stays nonempty, the
old writer visits at least every four active edges. Acceptance removes
its oldest word, and a granted-frame abort cancellation invalidates it.
Even the earliest arrival pattern, with successive gaps 1 and 8, leaves
at most two completed words. Including one partial cell bounds live
staging occupancy by three under these writer and ownership guarantees.
The sealed four-slot observation fixture separately qualified those legal
choices. [Coverage registry](coverage-registry.md)
