# Independent ingress preparation

**HOLD.** TM18 checks the live ingress component and qualifies an
input-derived packet scoreboard for TM20 binding. The directed storage
fixture retains both profiles and latencies. Production is NOT_RUN.

```sh
make multi-egress-ingress-preparation
make multi-egress-ingress-preparation RUN_ARGS="--directed-only"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision <full-sha>"
```

The preparation command exports reviewed sources into an isolated
projection. The hosted job uses the `full-ci` label and retains the
simulation summaries, sampled observations and detector evidence.

- [Original freeze](freeze.md), [scope revision](scope-revision.md) and [input projection](projection.json)
- [Mandatory coverage registry](coverage-registry.md), [coverage audit](coverage-audit.md),
  and the `component-coverage.jsonl` report in each coverage case.
- [Closure obligations](closure-obligations.md) and [detector matrix](detector-matrix.md)
- [Independence audit](independence-audit.md) and [TM20 qualification plan](qualification-plan.md)
- [Execution record](execution.md)
