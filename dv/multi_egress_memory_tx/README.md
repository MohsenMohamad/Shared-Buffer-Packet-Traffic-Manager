# Independent memory and TX verification

`make multi-egress-memory-tx-preparation` runs the SV/UVM fixture campaign
with the pinned simulator and UVM installation. Select a configuration
with `RUN_ARGS='--profile small --latency 2'`. Use `--installation` to
select a prepared checkout's toolchain from a worktree.

`make multi-egress-memory-tx-candidate` reports NOT_RUN and exits nonzero
until the production adapter is bound.

- [Hand-worked witnesses](witnesses.md)
- [Coverage and qualification plan](coverage-plan.md)
- [FP-TX](../../formal/multi_egress_memory_tx/plan.md)
- [RTL handoff](../../docs/implementation/memory-tx-handoff.md)

The runner retains logs and sampled edge streams under `.build/runs/`.
