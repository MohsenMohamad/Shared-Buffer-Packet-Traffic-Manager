# Independent memory and TX verification

`make multi-egress-memory-tx-preparation` runs the directed, continuous
traffic, replay and mutation gates. Select a configuration with
`RUN_ARGS='--profile small --latency 2'`. Use `--installation` to point a
worktree at a prepared checkout's pinned toolchain. Use `--smoke` for the
native randomization probe and deterministic directed cases.

The `memory_tx_env` configures the profile, latency, workload and agent
roles. A virtual sequence coordinates producer, sink, reset and RAM
sequencers on falling clock edges. Passive caller, memory and stream
monitors seal one rising-edge observation, including actual return lanes.
The RAM model drives the untagged response at fixed latency. An integration
adapter can supply the same observations with modeled roles made passive.

Factory test names use `memory_tx_<workload>_test` for `mixed`, `saturated`,
`single_egress`, `sparse` and `reset`. The default `memory_tx_test` is
directed. The runner records logs, coverage and traces under `.build/runs/`.

`make multi-egress-memory-tx-candidate` reports NOT_RUN and exits nonzero
until a production adapter is bound.

- [Report](preparation-report.md)
- [Hand-worked witnesses](witnesses.md)
- [Continuous traffic coverage](random-coverage.md)
- [Frozen coverage and production plan](coverage-plan.md)
- [FP-TX](../../formal/multi_egress_memory_tx/plan.md)
- [RTL handoff](../../docs/implementation/memory-tx-handoff.md)
