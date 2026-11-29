# Queue preparation evidence

The campaign qualifies the live SystemVerilog/UVM scoreboard against semantic
observations for the primary and small queue profiles. Production queue
binding, hardware acceptance, DUT coverage, performance and production
formal proof are pending. See the [acceptance matrix](README.md#frozen-acceptance-matrix)
and the [small-profile formal plan](../../formal/multi_egress_queues/README.md).

## Revision and access provenance

| Identity | Revision or check |
| --- | --- |
| Baseline `origin/main` | `aa050889c5a62ad6328ec6a7d5045fc67df97210` |
| Pool RTL [#36](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/36) | Head `4ff41054ce80cf5a59b053efdd610b982c297a43`, merged `6332bb1b6ff82f41f267f48ec2dabc287428a92e` |
| Pool qualification [#38](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/38) | Head `7b0ee4b7f290ea33db75ec23a67f14c0e22aafb7`, merged `aa050889c5a62ad6328ec6a7d5045fc67df97210` |
| Baseline main checks | [CI run 46233432732](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/46233432732), success including [full-ci-summary](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/46233432732/job/141256461029) |
| Frozen fixture, oracle and coverage | `8d95d1564a71228aedbf77e31419ded9c51ef1a5` |
| Formal frontend compatibility | `6feed71bbe09f4e1753ccf2b70180a457c514be0` |

The branch starts at the successful main SHA. Git refs and ancestry,
selected pull request ref fields, and Actions status and job identities
supplied the revision evidence. The sparse checkout used the
[baseline allowlist](../../verification/multi-egress-queues/baseline-allowlist.txt).
The public behavior, interface, verification and requirements inputs were
blob-checked against the baseline. Production RTL, feasibility implementations,
the results directory and the retained pool model, scoreboard and witnesses
stayed outside the projection. No retained checker was reused or audited.

During dependency review before the freeze, lines 7–83 of the implementation
plan exposed embedded historical feasibility and timing summaries. The linked
reports and implementations were unopened. The model, witnesses and coverage
used the normative queue, reset, verification and edge-observation text and
public declarations.

The doctor read audit traced the Makefile target, runner and imports, Git
provenance and failure capture, tool recipe and locks, and installed tool and
UVM dependencies. The prepared installation was copied to the sparse checkout
with activation paths relocated. Setup files, stamps and locks retained their
contents. The runtime trace found only metadata probes for absent excluded
paths. The full local repository and light commands enumerate all tracked
Markdown and Python/JSON/shell inputs respectively. Their audited reads
exceed the projection. Local verification used changed-file syntax and
diff checks and the scoped formal-source guard.

## Executed commands

```sh
make doctor
make multi-egress-queues-preparation JOBS=2 RUN_ARGS='--profile primary --timeout 120 --build-timeout 1200'
make multi-egress-queues-preparation JOBS=1 RUN_ARGS='--profile small --timeout 120 --build-timeout 1200'
make multi-egress-queues-candidate
yosys -Q -T -p 'read_slang --top queue_properties -DQUEUE_SMALL -Irtl/include/multi_egress rtl/include/multi_egress/tm_multi_fixed.sv dv/multi_egress_queues/queue_types.sv formal/multi_egress_queues/queue_properties.sv; stat'
git diff --check origin/main...HEAD
```

Run the HDL commands in the activated locked environment. The preparation
command uses the checked-in source registry and the locked UVM installation.
The per-case manifests retain complete compiler and simulator argv, tool
identities, source hashes, seed, intentional detector logs and sealed traces.
The runner saves them below `.build/runs/`. Recreate them with the commands
above and the frozen revision.

The locked dependencies SHA-256 is
`4bc7cf21fed06e8ba7e3a2196c45e5aa5e58897d0164c4c0af55d9d1ea3fdc38`.
The locked system package SHA-256 is
`13ce46997fccbd49662be8140443e7321e4c8a8d29a1efc54fd56dd11d797996`.

## Captured development failures

| Disposition | Symptom and resolution |
| --- | --- |
| Verification defect | The focused UVM capability probe ended at time zero without a run-phase objection. The corrected probe emitted its HDL completion marker. |
| Verification defect | Early Verilator elaboration rejected the name `matches`, cross-bin syntax, implicit static initializers, inherited `ref` directions and an implicit length widening. Captured logs and source patches precede the corrections. |
| Verification defect | Slang rejected an initialization-time input read and indexed increment/decrement in the formal monitor. The clocked initial assumption and explicit indexed assignments elaborated on the formal compatibility revision. |

## Results

| Check | Result | Scope |
| --- | --- | --- |
| Main doctor | PASS | Version probes, OpenSTA source, C++20 and solver SAT/UNSAT at clean baseline. |
| Primary directed | PASS | 130 of 130 required reachable bins. |
| Small directed | PASS | 50 of 50 required reachable bins. |
| Checker qualification | PASS | Each profile passed the legal neighbors and reported `BYPASS`, `LOST_EXCHANGE`, `WRONG_SUCCESSOR`, `DROPPED_HIGH_LANE`, `STALE_METADATA`, `ACTIVE_DRIFT`, `LIFETIME` and `SAMPLE` on the corresponding injected fault. |
| Seeded runs | PASS | Seeds 17, 31, 53, 67, 89, 113, 149 and 197 reached 2,048 checked publication-or-dispatch edges each on both profiles. Drain completed. |
| Exact seed-17 replay | PASS | Both replays reached 2,048 active edges and drained. SV compared all 3,552 primary and 3,205 small sealed samples. |
| Unbound candidate | NOT_RUN | Both profiles reported an unbound adapter. The runner exited 1 and Make exited 2. |
| Standalone formal elaboration | PASS | Selected Slang frontend elaborated the small-profile property source set. Production proof, covers and mutation execution remain NOT_RUN. |
| Changed-file checks | PASS | Python and JSON syntax, the scoped formal symbolic-source guard and Git whitespace. |

Both preparation profiles and the candidate command recorded clean source
revision `8d95d1564a71228aedbf77e31419ded9c51ef1a5`. The formal
compatibility commit changes only the unbound formal properties.
The preparation build used Verilator 5.054 and Accellera UVM 2020.3.2.
The HDL preparation source registry SHA-256 is
`90bfb1c105028fde2f32c0ffce147b10555ed0f1698a9e790e4d9ca87cf7947e`.

The raw profile run directories under `.build/runs/` are
`multi-egress-queues-preparation-primary-2026-11-29T064521.654518+0000-1c42088b`
and `multi-egress-queues-preparation-small-2026-11-29T064521.557705+0000-28bebba1`.
