# Scheduler preparation results

| Gate | Primary | Small |
| --- | --- | --- |
| Geometry | 4×4, 60–1,536 bytes | 2×2, 60–192 bytes |
| Queue qualification main-push CI and toolchain doctor | PASS | PASS |
| Directed sampled edges | PASS, 31,309 | PASS, 10,693 |
| RR lane × cursor × eligible mask | PASS, 256 | PASS, 128 |
| Concurrent bind count × full stalled lane | PASS, 16 | PASS, 4 |
| Required event, visit, depth, slot and token crosses | PASS | PASS |
| Nonzero cursor restart, mode pair × egress | PASS, 36 | PASS, 18 |
| Coincident retire/bind followed by next-edge emit | PASS, 4 lanes | PASS, 2 lanes |
| Physical capture placement | PASS, direct and rotated | PASS, direct and rotated |
| Named isolated faults and shutdown detector | PASS, 17 + 1 | PASS, 17 + 1 |
| Eight seeds, 2,048 stimulus RUN edges each | PASS, 3,474 drained frames | PASS, 750 drained frames |
| Seed 17 exact replay | PASS twice, 19,084 edges each | PASS twice, 6,218 edges each |
| Candidate action, production coverage and FP-SCHED proofs | NOT_RUN | NOT_RUN |

## Commands

```sh
export CXX=g++-14
source .tools/activate.sh
make doctor
make multi-egress-scheduler-preparation JOBS=3
make multi-egress-scheduler-candidate
python3 -m unittest discover -s tests/toolchain -p test_ci_workflow.py -v
git diff --check origin/main HEAD
```

Seeds were 17, 31, 53, 67, 89, 113, 149 and 197. Each seed drained to
zero queued and bound ownership. The primary random rates were 2.25 and
4.5 bytes/cycle. The directed fractional threshold cases used 0.25 and 0.5.
The unbound candidate action returned nonzero on both profiles.

In both 640-edge DRR windows, queues with quanta 64 and 128 each made
25 new visits. They bound 1,596 and 3,197 bytes, delivered 1,596 and
3,098 bytes, and ended with 4 and 3 bytes of residual deficit. The
ending work in flight was 0 and 99 bytes. The strict window bound 15
strict and zero lower frames. The capped window bound one of each.

The cursor witnesses cover all six directed mode changes and a RUN-only
restart in each mode. They check every egress after STOP, each mode
write and START, then check strict precedence and rotation. The planted
idle cursor clear reported CURSOR. The duplicate physical capture reported
SLOT_WRITE_COUNT. Both passed their legal neighboring cases.

The original expectation freeze and separate approved extension are recorded
in the PR. The SV reference model is byte-identical to the earlier PR head.
The selected frontend rejected cast assignment patterns in the first build.
Both failure captures were retained before typed records replaced the casts.
Clean run manifests, coverage records and traces are in ignored storage and
are uploaded by the hosted scheduler jobs. Hosted status is in the PR.

## Open items

- Bind exact production RTL with an adapter that observes physical writes
  and logical ownership controls. Run production simulation, coverage and
  FP-SCHED on the combined source tree.
