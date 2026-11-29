# Multi-egress queue qualification

| Profile | Checks | Result | Setup / hold slack (ns) | Area (µm²) |
| --- | --- | --- | ---: | ---: |
| Primary 4×4 | Live UVM, 130 mandatory bins, three seeds and exact replay | PASS | — | — |
| Small 2×2 | Live UVM, 50 mandatory bins, three seeds and exact replay | PASS | — | — |
| Small 2×2 | Unbounded FP-QUEUE and FP-ORDER, seven covers, eight-step BMC | PASS | — | — |
| Both | Three disposable RTL mutations and legal neighbors | In progress | — | — |
| Primary 4×4 | RTL owner's R01 map | FAIL, hold and capacitance | +6.23983 / −0.00873 | 762,239.49 |
| Small 2×2 | RTL owner's R01 map | FAIL, hold | +6.67697 / −0.00873 | 32,117.37 |

## Commands

```sh
make doctor
make multi-egress-queues-preparation JOBS=2 RUN_ARGS='--profile primary --timeout 120 --build-timeout 1200'
make multi-egress-queues-preparation JOBS=1 RUN_ARGS='--profile small --timeout 120 --build-timeout 1200'
tools/qualify_queues.sh "$FROZEN_PREPARATION_SHA" "$RTL_SHA"
```

The production command runs UVM, mutations, formal and covers on the combined
tree. CI retains per-case manifests, sealed samples and native code coverage.

## Open items

- Finish the pre-merge candidate gate, then confirm the maintainer's RTL merge in full hosted CI.
- R01 hold and primary capacitance are open. Composed timing and physical reset are tracked in [Decision 0010](../decisions/0010-multi-egress-queue-control.md).
- Admission, final-write timing, scheduler policy, TX and retirement are modeled. The queue RTL has no pool connection.

## TX binding contract regression

The frozen caller treated a spare successor slot as sufficient for selection.
The [scheduler contract](../spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping)
also limits the active frame to 16 remaining beats at the start of the edge.
The scoreboard detects a binding at 17 beats even when a cell retires on that
edge. It accepts a binding after that retirement and at exactly 16 old beats.

## Coverage and proof modes

Functional coverage uses observed, checked queue events. The native code
coverage report lists line, branch, expression and toggle points separately.

The small formal run checks both egresses, eight queues and eight descriptors.
A reset base and four induction obligations cover queues, links, commit ports
and metadata. The independent ordinal model tracks an abstract FIFO.
Seven covers reached. Capacity, drain and reuse with paced RX and TX reached step 127.
Eight bounded steps passed. The earlier combined induction and unrestricted
capacity reachability runs timed out.
See the [formal premises](../../formal/multi_egress_queues/README.md).
