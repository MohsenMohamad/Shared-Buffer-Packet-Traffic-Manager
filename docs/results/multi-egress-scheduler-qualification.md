# Independent scheduler qualification

| Merged-source check | Primary | Small |
| --- | --- | --- |
| Merged-source verdict | PASS | PASS |
| Frozen preparation and both physical layouts | PASS | PASS |
| Parked cursor and class-2 neighbor, both queue stages | PASS, blocked at 194 tokens | PASS, blocked at 26 tokens |
| Production directed bins, eight seeds, both seed-17 replays per stage | PASS | PASS |
| Full descriptor pool, per-queue maximum depth and 4,096 shaped stall edges | PASS, 256 descriptors | PASS, 8 descriptors |
| Shutdown detector and six observation faults per stage | PASS | PASS |
| 15 RTL faults, each with its original trigger and a passing neighbor on the mutated build | Small mutation scope | PASS |
| Focused 36-step cursor BMC and four named formal fault detections | Small formal scope | PASS |
| 24 symbolic covers, focused legal covers and bounded checks | Small formal scope | PASS |
| Composed ABC PDR safety, Z3 safety and depth-24 Z3 BMC | Small formal scope | TIMEOUT for each at 3,600 s in local and hosted runs |
| Compositional unbounded safety and integration | Hosted routing PASS, all four egresses | All eight hosted partition jobs PASS |
| Composed trial area (µm²), setup slack (ns) | 333,072.698, +4.56975 | 23,891.322, +4.89015 |
| Scheduler-only trial area (µm²), setup slack (ns) | 33,927.236, +4.77308 | 15,657.824, +4.79741 |
| Trial-map capacitance / transition / fanout | 10.73116 fF / 0.12826 ns / 10 | 13.49835 fF / 0.15453 ns / 10 |
| Trial-map electrical rules | not repaired at trial-map stage | not repaired at trial-map stage |
| Hold | pre-CTS, not evaluated | pre-CTS, not evaluated |

Both profiles hold cursor 0 with the class-3 peer and cursor 3 with the
class-2 neighbor. Both bind classes 0 then 1 at the competition boundary.
The original failure and repair are recorded in [the defect log](../bugs.md).

Full merged-source CI passed 53 primary and 122 small cases, the unbounded
partitions and symbolic covers. [Merged-source CI](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48588834640) · [Proof obligations](../../formal/multi_egress_scheduler/fp-sched.md)

The #44 merge has the qualified RTL tree. All 61 archived project input
hashes match, as do locked UVM and tool digests and normalized build and
solver commands. The sole merge conflict was the defect log. CI now derives
the RTL revision from merged main. [Main-push CI](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48581146406) · [Pre-merge evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48533710309)

Pre-merge composed attempts reached the 3,600-second runner ceiling.
The original Z3 runs used 360 seconds. [Extended attempts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48522914978)

| Native production coverage | Lines | Branches | Expressions | Directional toggles | Unresolved |
| --- | ---: | ---: | ---: | ---: | ---: |
| Primary, modeled queue | 20/20 | 32/32 | 269/270 | 4,267/4,736 | 0 |
| Primary, real queue | 33/33 | 44/44 | 358/359 | 8,163/8,932 | 0 |
| Small, modeled queue | 20/20 | 32/32 | 217/218 | 4,255/5,022 | 0 |
| Small, real queue | 33/33 | 44/44 | 280/281 | 8,222/9,566 | 0 |

All four hosted coverage reviews passed. The archives list width padding, fixed lane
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
RTL_SHA=$(git rev-parse origin/main)
make doctor
make multi-egress-scheduler-preparation JOBS=2
SCHEDULER_WITNESS=parked-cursor tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_WITNESS=parked-cursor-neighbor tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_FORMAL_MODE=focused tools/qualify_scheduler.sh "$RTL_SHA" primary
SCHEDULER_FORMAL_MODE=focused tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_FORMAL_MODE=partitioned tools/qualify_scheduler.sh "$RTL_SHA" small
SCHEDULER_FORMAL_MODE=integration-prove tools/qualify_scheduler.sh "$RTL_SHA" primary
make repo-check
python3 tools/check_light.py
```

## Open items

- Setup and area are the timing gates at Nangate45 typical and 10 ns. Final
  synthesis handles electrical repair. Physical design handles hold. [RTL trial maps](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/44)
- Reset release and end-to-end throughput at both memory latencies are open.
