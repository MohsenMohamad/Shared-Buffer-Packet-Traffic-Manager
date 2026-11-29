# Queue verification

The live UVM scoreboard checks production publication and binding commits,
FIFO order, head metadata, queue depth and the active bitmap. Admission,
publication timing, scheduler policy and TX retirement are modeled.

```sh
make multi-egress-queues-preparation
tools/qualify_queues.sh FROZEN_PREPARATION_SHA RTL_SHA
```

Use the validated toolchain. The production command builds in a disposable
worktree and writes evidence under `.build/queue-evidence/`.

## Frozen acceptance matrix

| Risk | Witness | Checker negative |
| --- | --- | --- |
| Empty bypass | Publish with an empty selection attempt | `BYPASS` |
| Singleton exchange | Dispatch the old entry and retain the new head | `LOST_EXCHANGE` |
| Multi-entry exchange | Dispatch the old entry and refill from its successor | `WRONG_SUCCESSOR` |
| Physical lanes | All masks, holes and highest lane alone | `DROPPED_HIGH_LANE` |
| Ownership | Saturation, near-full exchange, retirement and cleanup | `LIFETIME` |
| Reset | Live reset and ID reuse with distinctive metadata | `STALE_METADATA` |
| Untouched queue | Check every active bit and queue view | `ACTIVE_DRIFT` |
| Misaligned event | Check the cycle and epoch on every sample | `SAMPLE` |

The directed campaign gates all 130 primary and 50 small reachable bins.
Random runs require 2,048 active edges each and complete drain.
Seed 17 replays every sealed sample in a separate simulation.

[Preparation evidence](PREPARATION.md) · [Formal harness](../../formal/multi_egress_queues/) · [Qualification results](../../docs/results/queue-qualification.md)
