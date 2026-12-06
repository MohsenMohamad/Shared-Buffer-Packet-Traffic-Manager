# Scheduler preparation results

| Gate | Primary | Small |
| --- | --- | --- |
| Geometry | 4×4, 60–1,536 bytes | 2×2, 60–192 bytes |
| Required main-push CI and current-main doctor | PASS | PASS |
| Directed sampled edges | PASS, 30,384 | PASS, 9,936 |
| RR lane × cursor × eligible mask | PASS, 256 | PASS, 128 |
| Concurrent bind count × full stalled lane | PASS, 16 | PASS, 4 |
| Required event, visit, depth, slot and token crosses | PASS | PASS |
| Named isolated faults and shutdown detector | PASS, 15 + 1 | PASS, 15 + 1 |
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

Local runs used clean sources. Manifests, compile logs, SV bin records
and sampled streams are in ignored storage. Hosted scheduler jobs upload
these records as CI artifacts.
The prerequisite run and tested revisions are in the PR description.
Pre-freeze preflight listed instruction-file paths and commit subjects
before the scheduler projection was established.

The reserved SV identifier and width diagnostics were captured as
verification defects before correction. The whitespace finding was
captured and fixed. Exploratory primary rate runs
were superseded after seed 17 took 109,877 total RUN edges including drain.
Their manifests and partial traces remain in ignored run storage.

## Open items

- Rule on physical slot capture identity for simultaneous active-final
  acceptance and successor binding.
- Rule on nonzero cursor retention across idle RUN-low mode changes.
- Bind exact production RTL to the passive observation adapter and run
  production simulation, coverage and FP-SCHED.
