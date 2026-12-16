# Independent ingress preparation

**HOLD.** The independent SV oracle checks admission, capture, assembly,
publication, ordered disposition, cleanup and resource accounting.
The live stream fixture evaluates the five continuous workloads. A separate
storage fixture exercises read latency, slot ownership, holds and reset.

```sh
make multi-egress-ingress-preparation
make multi-egress-ingress-preparation RUN_ARGS="--directed-only"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision <full-sha>"
```

Make exports the reviewed projection into `.build/tm18-projections`. The
preparation job uses the approved declarations, stamped tools and explicit
TM18 source lists. Use the repository's `full-ci` label for hosted evidence.
Candidate binding and production execution remain NOT_RUN.

- [Original freeze](freeze.md) and [input projection](projection.json)
- [Component refinement](coverage-refinement.md) and [storage refinement](storage-coverage-refinement.md)
- [Infrastructure inputs](infrastructure-review.json) and [production qualification plan](qualification-plan.md)
- [Execution, scope and remaining gates](execution.md)
