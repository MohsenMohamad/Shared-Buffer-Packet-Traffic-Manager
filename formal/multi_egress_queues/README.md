# Queue formal verification

The production harness targets both egresses, all eight queues and all eight
descriptors of the small profile. Each live descriptor has one FIFO ordinal.
Removing an old head shifts the surviving ordinals in its queue. A publication
takes the next free ordinal after the edge's removals.

```sh
make multi-egress-queues-formal RUN_ARGS="--candidate-revision $RTL_SHA --preparation-revision $FROZEN_PREPARATION_SHA --timeout 480"
```

| Proof input or premise | Authority |
| --- | --- |
| Initial reset | The [reset contract](../../docs/spec/multi-egress-traffic-manager.md#reset-epochs-and-observation) initializes a fresh epoch. Safety admits one sampled reset edge and arbitrary later reset and stalls. |
| An offered descriptor is absent from all old queues | The [ownership contract](../../docs/spec/multi-egress-traffic-manager.md#admission-and-conservation) requires an old RX owner, distinct from all queued owners. The production publisher and ownership controller must provide this premise. |
| One scalar publication and one class selection per egress | The [edge ABI](../../docs/spec/multi-egress-interfaces.md#edge-observation) defines these opportunities. Empty selections exercise the no-bypass rule. |
| Fixed arbitrary metadata bit | [The symbolic-input recipe](../../docs/implementation/tasks/F01-formal-symbols.md) holds the chosen bit across all steps and resets. Every bit in the packed metadata has a legal witness value. |

Reset establishes the invariant. Separate preservation checks start from
the same arbitrary old invariant and prove queues, links, commit ports and
metadata. Their conjunction closes the induction. Link invariants connect
adjacent abstract ordinals to physical successors. Metadata compares an
arbitrary bit in each live entry, including refilled heads. Binding and
dispatch also compare the complete visible records.

Cover runs exercise resets and concurrent events. The capacity cover uses a
directed legal schedule. The bounded check runs with arbitrary stalls.
[Qualification results](../../docs/results/queue-qualification.md)
