# Compact queue preparation

| Profile | Checks | Result |
| --- | --- | --- |
| Primary 4×4 | 130/130 mandatory bins, compact identity witnesses, 20 checker negatives and legal neighbors | PASS |
| Small 2×2 | 50/50 mandatory bins, compact identity witnesses, 20 checker negatives and legal neighbors | PASS |
| Both | Eight seeds, 2,048 active edges each and complete drain | PASS |
| Both | Exact seed-17 replay, 6,114 primary and 5,636 small sealed samples | PASS |
| Both | Compact layout widths and locked toolchain checks | PASS |
| Production | Candidate binding, DUT coverage, RTL mutations, FP-QUEUE and FP-ORDER | Pending |

## Commands

```sh
make doctor
make multi-egress-queues-compact-preparation JOBS=2 RUN_ARGS='--profile primary --timeout 120 --build-timeout 1200'
make multi-egress-queues-compact-preparation JOBS=1 RUN_ARGS='--profile small --timeout 120 --build-timeout 1200'
make multi-egress-queues-candidate RUN_ARGS='--profile small'
make multi-egress-queues-formal RUN_ARGS='--profile small'
```

Run doctor on the merged contract base. Run the fixture with the validated
tools. The candidate and formal commands returned `NOT_RUN` and failed
the invocation while the binding is pending.

Seeds are 17, 31, 53, 67, 89, 113, 149 and 197.
The SV/UVM checker gates coverage and compares the entire replay.
The negative cases include a stale successor, another live descriptor with
the same tag, swapped egress lanes, and early reuse on a return edge.
The binding checker also rejects a selection with 17 old beats remaining
even when a cell retires on that edge.

Scoped Python and CI workflow checks passed. The local repository-wide
checks stopped at paths omitted from the sparse checkout.
The preparation emits logs, source manifests and sealed observations under
`.build/runs/`.

## Open items

- Bind actual compact queue offers, commits and settled state at candidate qualification.
- Run production UVM, RTL mutations, native coverage and formal on the named candidate.
- Connect actual capture, scheduler, TX, RAM and reset observations at integration.

[Coverage and field mapping](../implementation/queue-verification.md) ·
[Formal plan](../../formal/multi_egress_queues/) ·
[Earlier candidate results](queue-qualification.md)
