# Independent scheduler qualification

| Repaired candidate check | Primary | Small |
| --- | --- | --- |
| Repaired cursor and legal neighbor | Scheduled in production campaigns | PASS locally in both queue stages. With 26 tokens, cursor 0 held, then classes 0 and 1 bound in order. Class-2 neighbor held cursor 3. |
| Focused 36-step FP-SCHED BMC | Small scope | PASS, including actual current, park and charge controls |
| Full symbolic FP-SCHED | Small scope | Running ABC PDR and smtbmc Z3 with a 3,600-second limit per attempt |
| Production coverage closure | Pending code-point review | Pending code-point review |
| Composed area (µm²) and setup slack (ns) | 333,072.698 and +4.56975 | 23,891.322 and +4.89015 |
| Scheduler-only area (µm²) and setup slack (ns) | 33,927.236 and +4.77308 | 15,657.824 and +4.79741 |
| Trial-map capacitance / transition / fanout | 10.73116 fF / 0.12826 ns / 10, not repaired at trial-map stage | 13.49835 fF / 0.15453 ns / 10, not repaired at trial-map stage |
| Hold | Pre-CTS, not evaluated | Pre-CTS, not evaluated |

Setup and area are the timing gates. The Nangate45 typical trial map used the
10 ns reference clock. See the [RTL measurement report](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/44).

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
make repo-check
python3 tools/check_light.py
```

## Open items

- Complete production campaigns and classify every native code-coverage hole.
  Reconcile live counts, mandatory bins and replay results with each profile's
  hosted artifacts.
- Finish the full FP-SCHED attempts and retain the elapsed time and outcome
  for each engine. The prepared installation has Z3 and ABC PDR. Bitwuzla
  and Yices are unavailable.
- Preserve the [original cursor defect](../bugs.md) and its initial formal,
  directed and seeded evidence. The PR description records the original and
  repaired source identities and hosted artifacts.
- Design-rule repair belongs to final synthesis. Hold closure belongs to
  physical design. Reset release and both memory-latency throughput checks
  remain integration work.
