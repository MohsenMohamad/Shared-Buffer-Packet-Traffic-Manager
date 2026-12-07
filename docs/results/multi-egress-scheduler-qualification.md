# Independent scheduler qualification

| Check | Primary | Small |
| --- | --- | --- |
| Candidate verdict | Blocked by CURSOR | Blocked by CURSOR |
| Preparation fixture including negatives, legal neighbors, both placements and seed-17 replay | Pass | Pass |
| Production directed suite, modeled queues and real queues | 29,261 edges each | 10,303 edges each |
| Mandatory RR cursor/mask, restart, stalled-lane crosses | 256, 36, 16 | 128, 18, 4 |
| Same-edge retire/bind and next-edge emit | 4 lanes, direct replacement | 2 lanes, direct replacement |
| Passive observation faults and legal witness | 6 of 6 detected, witness passed | 6 of 6 detected, witness passed |
| Eight frozen seeds per queue stage | 0 of 8 completed | 1 of 8 completed, seed 197 drained 109 frames |
| Seed-17 exact production replay | Baseline failed | Baseline failed |
| Full descriptor stress and 4,096 edges of phased shaped stalls | 256 descriptors used, 401 publications drained | 8 descriptors used, 306 publications drained |
| Partial real-queue code coverage with stress, line / branch / expression / toggle | 33/33, 39/40, 306/357, 5,782/8,808 | 33/33, 40/40, 271/279, 7,277/9,442 |
| Disposable RTL mutations | Small profile scope | 12 of 12 named detections and passing unmodified witnesses |
| FP-SCHED symbolic safety, BMC and cover campaign | Small profile scope | Timed out |
| FP-SCHED focused BMC and token lemma | Small profile scope | CURSOR counterexample at step 33. Unbounded bucket recurrence under eligible charge. |
| FP-SCHED covers across symbolic and focused runs | Small profile scope | All required cover families witnessed. See [FP-SCHED](../../formal/multi_egress_scheduler/fp-sched.md). |
| RR 640-edge window, per lane, two classes, shaping off, always-ready sink | 79 eligible, contested and dispatched, 0 missed | 79 eligible, contested and dispatched, 0 missed |
| DRR credit identity, quanta 64/128, continuously backlogged eligible classes, shaping off, always-ready sink | 25/25 new and 25/24 completed visits, 1,596/3,197 bytes bound and 1,596/3,098 delivered. Initial deficit and outstanding bytes zero. Final deficit 4/3 and outstanding bytes 0/99. | Same |
| DRR weighted service difference, scaled by both quanta | −320 within ±319,296 | −320 within ±61,248 |
| Strict uncapped and capped, continuously backlogged strict, port credit available, ready sink | 15/0 strict/lower binds uncapped and 1/1 capped | 15/0 uncapped and 1/1 capped |
| Composed setup/hold slack (ns) | +4.54084 / −0.00935 | +4.90311 / −0.00935 |
| Composed capacitance slack (fF) | −0.25986 | −3.02705 |

The weighted bound uses at most one new-visit difference and the deficit
ranges of both classes. Per-queue and per-port interval charge checks ran on
every accepted RUN edge. Shaped stall counters record the largest interval
debt for each queue and port.

## Commands

```sh
export CXX=g++-14
source .tools/activate.sh
make doctor
make multi-egress-scheduler-preparation JOBS=2
tools/qualify_scheduler.sh "$RTL_SHA" primary
tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_WITNESS=parked-cursor tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_WITNESS=parked-cursor-neighbor tools/qualify_scheduler.sh "$RTL_SHA" small
```

## Open items

- Fix the repeated rotation of an already parked visit and rerun the seed
  campaign. The small real-queue witness fails at edge 33. See the
  [bug record](../bugs.md).
- Complete the code coverage audit after the seed campaign passes. Artifacts
  list the denominator, uncovered points and reviewed constant fields.
- Close full small-profile safety. The composed solver stalled in reachable
  base and induction queries with symbolic FIFO metadata, visit state and
  Q16.16 arithmetic. The focused BMC identifies a reachable counterexample.
- Composed hold is the inherited compact queue-depth feedback miss. The compact
  queue capacitance misses were −0.09755 fF primary and −4.42241 fF small.
  The composed violations have different magnitudes. See the
  [compact queue timing](compact-queue-candidate.md). Reset release timing
  and throughput at both memory latencies remain integration work.
- Confirm the exact merged scheduler source in hosted CI before marking DV ready.
