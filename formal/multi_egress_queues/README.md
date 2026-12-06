# Queue formal verification

Start with the small profile's two egresses, eight queues and eight
descriptors. The independent model assigns each queued descriptor a FIFO
ordinal. An old-head pop shifts the surviving ordinals. A publication takes
the next ordinal after removals.

| Premise or obligation | Source |
| --- | --- |
| Initial local reset, later reset and arbitrary stalls | [Local reset and release](../../docs/spec/reset-timing.md#production-release). Prove empty state and suppressed commits during reset. |
| One publication from an old, owned, unqueued descriptor | [Publication and ownership](../../docs/spec/multi-egress-traffic-manager.md#datapath-and-ordered-events). Check ownership and final-write pairing at the caller boundary. |
| At most one eligible selection per physical egress | [Binding rule](../../docs/spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping). Scheduler and TX provide eligible class and pre-edge slot state. Empty attempts exercise no bypass. |
| Head, binding and dispatch | [Compact records](../../docs/spec/multi-egress-interfaces.md#queue-and-binding-records). Check descriptor, queue/lane and the matching binding's metadata. |
| Arbitrary stimulus and fixed metadata witness | [F01](../../docs/spec/formal.md#selected-frontend-and-arbitrary-inputs). Use explicit inputs. Keep the selected bit stable across resets. Cover all 45 small-profile metadata bits in the retention property. |

Keep FIFO order, bounded depth and merged updates in the invariant.
Keep uniqueness, link adjacency, active coherence and dispatch selection
in separate preservation jobs where useful. Compare metadata at live
heads, refills and bindings. Use published inputs for metadata transport.
Observer epoch and sequence stay in the DV ownership ledger.

Reach empty publication, singleton and multi-entry exchanges, concurrent
pop, capacity followed by drain and reuse, and reset with active ownership.
Run cover schedules separately from arbitrary-stall safety. Record
proof, cover, bounded and timeout outcomes separately.

[Preparation plan](../../docs/implementation/queue-verification.md) ·
[Compact qualification](../../docs/results/queue-compact-qualification.md) ·
[Earlier candidate proof results](../../docs/results/queue-qualification.md)
