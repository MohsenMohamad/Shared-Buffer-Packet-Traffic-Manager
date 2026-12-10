# Independent scheduler qualification

| Repaired candidate check | Primary | Small |
| --- | --- | --- |
| Frozen preparation and both physical layouts | PASS | PASS |
| Parked cursor and class-2 neighbor, both queue stages | PASS, blocked at 194 tokens | PASS, blocked at 26 tokens |
| Production directed bins, eight seeds, both seed-17 replays per stage | PASS | PASS |
| Full descriptor pool, per-queue maximum depth and 4,096 shaped stall edges | PASS, 256 descriptors | PASS, 8 descriptors |
| Shutdown detector and six observation faults per stage | PASS | PASS |
| 15 RTL faults, each with its original trigger and passing mutated neighbor | Small mutation scope | PASS |
| Focused 36-step cursor BMC and four named formal fault detections | Small formal scope | PASS |
| Symbolic cover, both physical egresses, and focused legal cover and BMC | Small formal scope | PASS |
| Composed ABC PDR safety, Z3 safety and depth-24 BMC | Small formal scope | Local TIMEOUT for each at 3,600 s |
| Compositional unbounded safety and integration | Primary integration PASS locally | All eight partition jobs PASS locally |
| Composed trial area (µm²), setup slack (ns) | 333,072.698, +4.56975 | 23,891.322, +4.89015 |
| Scheduler-only trial area (µm²), setup slack (ns) | 33,927.236, +4.77308 | 15,657.824, +4.79741 |
| Trial-map capacitance / transition / fanout | 10.73116 fF / 0.12826 ns / 10 | 13.49835 fF / 0.15453 ns / 10 |
| Trial-map electrical rules | not repaired at trial-map stage | not repaired at trial-map stage |
| Hold | pre-CTS, not evaluated | pre-CTS, not evaluated |

Both profiles hold cursor 0 with the class-3 peer and cursor 3 with the
class-2 neighbor. Both bind classes 0 then 1 at the competition boundary.
The original failure and repair are recorded in [the defect log](../bugs.md).

| Native production coverage | Lines | Branches | Expressions | Directional toggles | Unresolved |
| --- | ---: | ---: | ---: | ---: | ---: |
| Primary, modeled queue | 20/20 | 32/32 | 269/270 | 4,267/4,736 | 0 |
| Primary, real queue | 33/33 | 44/44 | 358/359 | 8,163/8,932 | 0 |
| Small, modeled queue | 20/20 | 32/32 | 217/218 | 4,255/5,022 | 0 |
| Small, real queue | 33/33 | 44/44 | 280/281 | 8,222/9,566 | 0 |

The small counts come from the stored native databases with the current
point dispositions applied. The archive lists width padding, fixed lane
bits, capacity fraction bits and credit headroom by signal and direction.
Locked Verilator 5.054 samples the selector expression after the taken
branch sets its found flag. A 24,576-case selector sweep confirmed the branch
was taken while that expression counter stayed zero.

Balanced packet RR committed all 79 eligible and contested opportunities
per lane in 640 edges. Under two continuously backlogged classes, disabled
shaping and an advancing sink, DRR added 25 quanta per class and bound 1,596
and 3,197 bytes. Residual credits were 4 and 3 bytes. The weighted difference
was −320 against bounds 319,296 primary and 61,248 small. The strict window
had 15 high and zero lower bindings without shaping, and one of each when
the high class became token-blocked. Queue and port envelope checks passed.

## Commands

```sh
export CXX=g++-14
source .tools/activate.sh
make doctor
make multi-egress-scheduler-preparation JOBS=2
SCHEDULER_WITNESS=parked-cursor tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_WITNESS=parked-cursor-neighbor tools/qualify_scheduler.sh "$RTL_SHA" small
tools/qualify_scheduler.sh "$RTL_SHA" primary
tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_FORMAL_MODE=partitioned tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_FORMAL_MODE=integration-prove tools/qualify_scheduler.sh "$RTL_SHA" primary
make repo-check
python3 tools/check_light.py
```

## Open items

- Confirm both production stages and the scoped FP-SCHED jobs in full hosted
  CI. See [proof scope and premise mapping](../../formal/multi_egress_scheduler/fp-sched.md).
- Setup and area are the timing gates at Nangate45 typical and a 10 ns
  reference clock. Final synthesis handles electrical repair. Physical
  design handles hold. [RTL trial maps](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/44)
- Reset release and stream throughput at both memory latencies remain
  integration checks.
