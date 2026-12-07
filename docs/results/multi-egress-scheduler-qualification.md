# Independent scheduler qualification

| Check | Primary | Small |
| --- | --- | --- |
| Candidate verdict | Blocked by CURSOR | Blocked by CURSOR |
| Frozen production directed suite, modeled queues and real queues | 29,261 edges each | 10,303 edges each |
| Checked RR cursor/mask, restart, stalled-lane crosses | 256, 36, 16 | 128, 18, 4 |
| Same-edge retire/bind and next-edge emit | 4 lanes, direct replacement | 2 lanes, direct replacement |
| Passive observation faults and legal witness | 6 of 6 detected, legal witness passed | 6 of 6 detected, legal witness passed |
| Eight frozen seeds per queue stage | 0 of 8 completed | 1 of 8 completed, seed 197 drained 109 frames |
| Seed-17 exact replay | Blocked by the baseline failure | Blocked by the baseline failure |
| Disposable RTL mutations | Small profile scope | 12 of 12 named detections and passing unmodified witnesses |
| FP-SCHED full safety and covers | Small profile scope | Timed out |
| FP-SCHED focused BMC and token lemma | Small profile scope | Cursor counterexample at step 33, token recurrence proved |
| RR 640-edge window, per lane | 79 eligible, contested and dispatched, 0 missed | 79 eligible, contested and dispatched, 0 missed |
| DRR scaled weighted service difference and bound | −320 within ±319,296 | −320 within ±61,248 |
| Strict uncapped and capped windows, strict/lower binds | 15/0 and 1/1 | 15/0 and 1/1 |
| Composed setup/hold slack (ns) | +4.54084 / −0.00935 | +4.90311 / −0.00935 |
| Composed capacitance slack (fF) | −0.25986 | −3.02705 |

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
  campaign. The small real-queue witness fails at edge 33. See [bug record](../bugs.md).
- Full code coverage requires the remaining seeded runs. The denominator
  and uncovered points are recorded in the scheduler artifacts.
- Close full small-profile safety and pending covers. The initial solver
  stalled in the composed reachable base and induction with symbolic FIFO
  metadata, visit state and Q16.16 arithmetic. The focused witness and token
  lemma carry their own scoped verdicts. See [FP-SCHED](../../formal/multi_egress_scheduler/fp-sched.md).
- RR uses shaping off, balanced two-class offered load per lane and an
  always-ready sink. DRR uses two continuously backlogged eligible classes
  and no shaping, with an always-ready sink. New visits were 25/25 and
  completed visits 25/24. Bound bytes were 1,596/3,197 and delivered bytes
  1,596/3,098. Initial deficits and outstanding bytes were zero. Final
  deficits were 4/3 and outstanding bytes 0/99. The count of new visits differs
  by at most one. The residual ranges give the weighted bound independently
  of the measured credit identity.
- Shaping uses the per-queue and per-port interval charge check. Strict
  starvation assumes continuous eligible strict backlog, available port
  credit and a ready sink. Queue shaping created a lower-class opportunity
  when strict was blocked. Memory-latency throughput remains an integration
  obligation.
- Composed hold is the inherited compact queue-depth feedback miss. The compact
  queue capacitance misses were −0.09755 fF primary and −4.42241 fF small.
  The composed violations have different magnitudes. See the
  [compact queue timing](compact-queue-candidate.md). Reset release timing
  remains open at the wrapper boundary.
- Confirm the exact merged scheduler source in hosted CI before marking DV ready.
