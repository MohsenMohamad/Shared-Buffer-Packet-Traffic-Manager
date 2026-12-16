# TM18 execution record

**HOLD.** Scoped doctor passed. The directed component fixture campaign passed
46 cases in primary and small, plus one build. The unbound candidate command
reported NOT_RUN and exited 64. Hardware, production proof and DUT coverage
are NOT_RUN.

| Executed check | Result |
| --- | --- |
| Reviewed projection | 36 inputs matched all reviewed blobs |
| Scoped doctor | Five capability cases passed on the pinned toolchain |
| Rotation, immediate cleanup, deferral and epoch reuse | Seven clean directed runs |
| Exact cold replay | 21 raw samples matched in live SV for each profile at seed 17 |
| Admission arithmetic and legal length sweep | 1,477 primary and 133 small lengths checked in live SV |
| Detector qualification | 35 fault cases reached the named first alarm and two detector-removal cases reported the intended miss |
| Standalone candidate | NOT_RUN, exit 64 |

## Identities and reproduction

- Main `8405a5b196d5d8ab932d26791fcc757e070aef30`
- Oracle freeze `6abf05aebdeaba6140496a92c2dae546dd1f9d08`
- Executed branch source `da056768d5996e3234b7fa966b8997a78f72c562`
- Isolated fixture snapshot `10c34053207d836f2797f09eb9174bd5294f9138`
- Run `tm18-fixture-20261216T141834115139Z`, summary SHA-256
  `513a3b18a6492b04ae77a4b103b9ab94036c7b61487681522013d0955f04d0ae`
- Scoped doctor `tm18-doctor`, summary SHA-256
  `be6fb089ce3a18fb981943afd457e63be6f0fb919a2348c22d31ef192f70c043`

Source selection is the reviewed fixed declaration package, stamped UVM
2020.3.2 and the explicit DV sources in the fixture runner. Verilator 5.054
ran the sealed fixtures in two-state simulation. The projection manifest
contains the remaining approved inputs and their hashes. No target or
dependency RTL body or retained checker entered the expectation workspace.

Run doctor from the projection with the installed and relocated locked
environment selected. The scoped target uses the repository capability
function and the normal evidence gate.

```sh
make -f - doctor <<'MAKE'
.PHONY: doctor
doctor:
	python3 -B -c 'import sys; sys.path.insert(0,"tools"); from doctor import qualify; from evidence import Run; r=Run(".build/runs/tm18-doctor"); qualify(r); sys.exit(r.finish())'
MAKE
python3 dv/ingress_preparation/run_fixture.py fixture
python3 dv/ingress_preparation/run_fixture.py candidate --candidate-revision "$rtl"
```

Raw observations, manifests and command logs are under `.build/runs` in
the projection. The retained initial doctor failure was a tool-environment
error caused by omitting SBY's installed Click search path. Its corrected
run used the staged installed path. A fixture build failure from a reserved
SV identifier was classified as a verification defect and retained before
renaming the identifier. The rank-removal hook changes only the qualification
subclass. Width casts preserve the frozen arithmetic and comparisons.

## Open gates

- Export reviewed sections of `Makefile`, `tools/run.py` and their transitive
  suite, source-list and provenance paths for runner registration. Export
  the TM18 rows of `docs/implementation/plan.md` and the P07 constrained
  random capability pattern. These paths have no approved projection entry.
- Define a hosted projection-only job and a ruling for the requested full CI
  route. The existing full route includes dependency simulation and related
  evidence, so it did not execute these fixtures under the public projection.
- Finish the signal-level agents, continuous workloads at frozen budgets,
  reachable bin denominators, all detector pairs and allowed cleanup
  alternatives. Extend the raw binding for composed TX, storage and lookup
  observations. The current cleanup model uses the full-ring contention
  bound for safe deferral.
