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

Run production qualification from a clean DV checkout with the exact RTL SHA
present locally.

```sh
make multi-egress-memory-tx-candidate RUN_ARGS='--profile all --latency all --candidate-revision 582ba3cae05fa85efcd0ade827d56ef567bd11d2'
```

`--stage A` selects the controller, `--stage B` adds the production scheduler,
queues, frame slots, links and payload store, and `--stage C` adds the pools.
Use `--store-only`, `--service-only`, `--rtl-mutations` or `--formal prove`
for focused runs. The runner creates a detached combined worktree and saves
both revisions, the effective tree and source hashes in case manifests.

- [Preparation report](preparation-report.md)
- [Production qualification](../../docs/results/multi-egress-memory-tx-qualification.md)
- [Proof, mutation and coverage boundaries](qualification-boundaries.md)
- [Hand-worked witnesses](witnesses.md)
- [Continuous traffic coverage](random-coverage.md)
- [Frozen coverage and production plan](coverage-plan.md)
- [FP-TX](../../formal/multi_egress_memory_tx/plan.md)
- [RTL handoff](../../docs/implementation/memory-tx-handoff.md)
