# Queue verification

The compact SystemVerilog/UVM preparation checks publication, FIFO order,
physical dispatch lanes, binding metadata and settled queue state.
The fixture models capture, admission, final writes, selections and retirement.
The production adapter samples the actual queue ports and settled state.

```sh
make multi-egress-queues-compact-preparation RUN_ARGS='--profile primary'
make multi-egress-queues-compact-preparation RUN_ARGS='--profile small'
tools/qualify_queues.sh "$FROZEN_PREPARATION_SHA" "$RTL_SHA"
```

Use the validated toolchain. Case logs, manifests and sealed samples are under
`.build/runs/`. The directed suite checks mandatory bins and qualifies named
checker failures with legal neighbors. Seeded runs require 2,048 active edges,
complete drain and exact seed-17 replay.

- [Checks and coverage mapping](../../docs/implementation/queue-verification.md)
- [Compact preparation results](../../docs/results/queue-compact-preparation.md)
- [Compact production results](../../docs/results/queue-compact-qualification.md)
- [Formal binding plan](../../formal/multi_egress_queues/)
- [Earlier preparation](PREPARATION.md) and [candidate results](../../docs/results/queue-qualification.md)
