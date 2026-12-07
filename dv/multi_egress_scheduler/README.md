# Independent scheduler verification

`make multi-egress-scheduler-preparation` runs the passive SV/UVM campaign
against a standalone signal fixture for both profiles. Use
`RUN_ARGS='--profile small'` or `RUN_ARGS='--profile primary'` to select one.
`RUN_ARGS='--profile small --smoke'` checks signal transport alone.

The fixture uses descriptor links and rotating masks. The scoreboard uses
per-queue FIFOs, independent cursor/visit and balance history, and pre-edge TX
ownership. SV checks complete edges, bound and delivered accounting, required
functional bins, isolated detector alarms and exact seed-17 stream replay.
The directed campaign crosses idle mode changes and RUN-only restarts on
every egress. It checks actual slot writes for direct replacement and
physical-slot rotation during coincident retirement and binding.
See the [verification plan](verification-plan.md) and
[FP-SCHED plan](../../formal/multi_egress_scheduler/fp-sched.md).

Use `tools/qualify_scheduler.sh RTL_SHA PROFILE` to run the production command
in an isolated worktree. It runs the standalone scheduler with a modeled
queue, then the production scheduler and cached queues. Small also runs the
RTL mutations and FP-SCHED. Both use the component local reset.

See the [qualification report](../../docs/results/multi-egress-scheduler-qualification.md).
Manifests and raw edge streams are in ignored `.build/runs/` and the hosted
scheduler matrix artifacts.
