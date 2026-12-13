# Blind RTL mutation study — measurement population

Phase A contains 110 independent patches rooted at
`1280fdd9053042a17be99af4b781fbba963d332a`.
[The main-push workflow for that revision passed](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49129485809).

| Block | Semantic | Mechanical | Total |
| --- | ---: | ---: | ---: |
| Resource pools | 14 | 6 | 20 |
| Descriptor queues | 14 | 6 | 20 |
| Scheduler | 21 | 9 | 30 |
| Payload memory and TX | 28 | 12 | 40 |
| Total | 77 | 33 | 110 |

`manifest.csv` gives each patch's identity, contract rationale, applicability,
and compilation outcome. SHA-256 of the CSV bytes is
`67bad2816e9ed5c956b8997de9cfdf8da5c87a3442143f487c217f417f3f2bfe`.

From a disposable checkout of the base, use
`git apply --check /absolute/path/to/<mutant_id>.patch` and apply one patch
at a time. Each patch is independent of the others.

Baseline and mutant checks used Verilator 5.054 and pinned Yosys Slang on
both production profiles and RAM latencies. Manifest observability notes
flag cases for later classification. Functional assessment is pending.

[Reproducibility](reproducibility.md) records the eligible inventory,
selection and split procedures, compilation matrix, and rejection counts.
