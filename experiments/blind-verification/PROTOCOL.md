# Blind RTL verification effectiveness protocol

Production, verification, constraints and registries are frozen at
`1280fdd9053042a17be99af4b781fbba963d332a`. The measurement population is
`b186bbcf2d89ef40b97cd9fd65001795f6db79d7`, verified against PR 52's head ref.
Only the pinned measurement manifest and named patch blobs enter the runner.
The projection exposes ID, block, path, SHA-256, profiles and RAM latencies.
The pilot takes the first two IDs per block in ascending lexical order.
The other 102 IDs are assigned in lexical order by index modulo shard count.

## Baseline and simulation

Use `study.py plan` to publish the projection and pilot list, followed by
`study.py baseline`. `suites.py` registers the precise Verilator compile and
SV workload invocations derived from the following frozen production runners.
Commands, tool hashes, selected workload IDs, run times, observations and source
identities are retained per configuration. The locked installation must pass
`make doctor` before it is used. Record the doctor evidence with the results.

| Block | Designer boundary and workload | Independent DV boundary and workload |
| --- | --- | --- |
| Pools | `dv/designer/multi_egress_pools.py` component, seven directed cases at 17, random 17/31/53 each 1,024 active edges, seed-17 replay | `tools/multi_egress_pools.py` production component, 15 legal fixture witnesses, eight constraint-random seeds 17/31/53/67/89/113/149/197 and seed-17 replay, 2,048 active-edge floor |
| Queues | `dv/designer/multi_egress_queues.py` real queue, directed neighbor plus combined 768-edge random phase at 17/31/53 and replay | `tools/multi_egress_queues.py` compact production adapter, directed, legal TX slot neighbor, random seeds 17/31/53 with 2,048 active edges and replay |
| Scheduler | `dv/designer/multi_egress_scheduler.py` real queue, directed plus three legal assertion neighbors, combined 1,024-edge random phase at 17/31/53 and replay. `scheduler_park_witness.py` two legal park cases | `tools/multi_egress_scheduler.py` modeled and real queue, directed, legal adapter and parked-cursor witnesses, full-depth/numeric stress, eight registered seeds with at least 2,048 active edges and two seed-17 replays |
| Memory/TX | `dv/designer/memory_tx_smoke.py` A standalone controller and B composed scheduler/queue/storage. Two legal assertion neighbors, combined directed/service/2,048 random edges at 17/31/53 and seed-17 replay | `tools/multi_egress_memory_tx.py` A standalone, B composed, C pooled, and store-pin sub-boundary. A/B legal directed and length sweep, five workloads × 20 seeds with 8,192 active-edge floor and seed-17 replays. B composed stress at 401 with 65,536-edge floor and six primary service modes. C three pooled seeds and three native witnesses |

Use primary and small geometry, with latencies 1 and 2 for Memory/TX subject
to the manifest applicability. Run the block's own registered suites. Keep
assertion macros, built-in assertions, time scales and runtime flags from each
harness. Designer pools and designer queues/scheduler enable their registered
embedded pool or queue macro. Scheduler and Memory/TX retain designer bind
assertions where the registered build includes them. DV retains each original
production harness's `--assert` and coverage flags. Build once per effective
tree, harness, profile and latency. Preserve seed-17 replay observations from
that same environment and configuration. Added trace destinations use the
bench's existing observation switches.

Individual pool selections omit the invalid caller-guards execution and its
whole-campaign merged coverage check. The independent queue UVM factory
adapter invokes the registered legal directed witnesses and their existing
coverage checkpoint without the interleaved corrupted observations. The
original caller, driver, monitors, scoreboards, stimulus methods and DUT
remain byte-identical. The early-slot and designer invalid caller probes
are excluded. Scheduler and Memory/TX observation corruption,
checker qualification negatives, prior RTL plants and their plant-only cases
are excluded. The Memory/TX legal-directed route retains native targets and
avoids the default fault-injected route. Its separate coverage merge depends on
the excluded detector-qualification input. Local designer pool self-probes
inside legal directed tasks call checker helpers without driving the DUT.
Their expected outcomes are ignored and any self-probe failure is invalid.
No simulation detection is
attributed to coverage merge, lint, synthesis or STA.

The exact source tree is created from the baseline per execution configuration.
Apply one SHA-256-verified patch and accept modifications only to existing
production SystemVerilog under `rtl/multi_egress/`. Confirm tracked inputs
match the index and record both baseline and effective tree IDs. Require
Verilator elaboration to reach the affected implementation from the bench top
via the same configuration and source list. A missing demanded binding
is invalid. A boundary that excludes the affected source is not applicable.

Designer simulation wall limit is 120 s and build limit 900 s, except the
standalone park witness build limit of 300 s. DV simulation limits are 1,200 s
for pools, 120 s for queues, 600 s for scheduler and 300 s for Memory/TX.
DV build limit is 1,200 s. Elaboration uses the simulation wall limit.
Every baseline trial must complete its original live checks and completion
marker and produce its required observations. Empty selections, missing
executables and missing observations fail closed. The complete baseline
also requires passing the formal selection below.

## Attribution and formal

Capture named frozen SV scoreboard or behavioral-model failures, designer
external assertions, embedded RTL assertions, DV assertions, and an existing
functional watchdog as separate detector sources. Embedded RTL assertion
termination censors that execution's checker. Coverage-only and unattributed
failures, return codes, crashes, missing evidence and wall limits are not
detections. Missing, duplicate and mixed monitor records, no active physical
checks, seed replay divergence and ambiguous no-work counts require diagnosis. Record the failing edge when provided by the bench and report
unknown phase for combined tests where failure-phase evidence is absent.
Complete every applicable test in a surviving category. After a named
functional failure, stop that category within that configuration and record
which tests did not execute. Both sides execute independently.

Use `proofs.py jobs_for` for the frozen hosted proof routes. Resource pools
use eight small lemmas, standard and exhaustion covers, and the primary
prefix cover at 480 s. Queues use the small invariant partitions, semantic
and capacity covers and BMC at 480 s. Scheduler uses legal focused checks,
partitioned safety and cover, including primary integration. Focused and
primary jobs use 600 s and the small separately hosted partitions and cover
use 3,600 s. The registered optional composed scheduler safety route is
separate from default production CI. FP-TX uses the exact hosted composed and
partitioned modes for each profile and latency, with depths and wall limits
in the registered job IDs. Each frozen native formal handler owns proof
construction and execution. Disposable Memory/TX candidate/merge identities
carry the effective tree and preserve its ordinary clean checkout verifier.

Run the same proof selection only on complete dual simulation survivors.
An independent named safety counterexample with a native failing witness is
a formal detection. Unreached covers and inconclusive/timeout proofs are
separate. Preserve property IDs, observed counterexample depth and evidence
digest. No patch descriptions or source-bearing mutant artifacts are used
for classification before the opaque outcome table is frozen.

## Aggregation and evidence

`control.py` checks whole-population stage completeness and emits exact
denominators, missing and invalid configurations, plus a deterministic
opaque table and digest. Matched scope intersects the two sides by
applicable profile, latency and boundary. Full scope uses all registered
workloads and boundaries and applicable formal on dual simulation survivors.
A mutant counts once per comparison. Different seed counts, stimuli and
integration scope do not support an equal-budget comparison.

Keep metadata and raw source-bearing evidence in separate artifacts.
Commit the protocol and freeze digests before opening any measurement
description, patch contents or mutant trace for diagnosis. Post-freeze
diagnostics do not change blind result identities.

Clean-baseline infrastructure corrections before the pilot normalized UVM
completion records to their live report lines, supplied the registered pool
proof capture inputs, and enabled hidden-path artifact collection. Large text
observations are compressed after the last replay that consumes them. No
selected workload, source, assertion, solver or outcome rule changed.

Pool observation validation uses its live monitor stream for random and directed
cases. The optional witness listing can be empty on the random cases.

The first hosted queue formal adapter lacked the frozen handler's source-set
field. The modeled scheduler boundary binds the scheduler core directly.
The study registration corrects both conditions. The next baseline run
reruns those affected records and retains individually passing records from
run 49137109320 whose baseline tree, configuration and workloads match.
Adopted records point to the prior evidence run and record SHA-256.

The pilot produced an unattributed `POOL_ASSERT` record where Verilator
reported a source basename. The study parser recognizes the registered pool,
queue and designer assertion basenames and the frozen pool assertion labels.
Affected configurations are rerun. Passing baselines and complete pilot
records from run 49138397460 can be adopted by record digest and exact
effective tree after reapplying the patch in isolation. The stimulus,
stopping rules and functional verdict criteria remain the same.

During the full simulation run, the frozen standalone serializer witness
emitted its live comparison failure as a sentence from a source basename.
The parser now recognizes that exact witness message and reports its
standalone detector boundary and failing beat. The correction reruns
affected configurations. Completed compatible records from run 49145542561
can be carried forward by exact source tree, configuration and artifact
digest. Formal evidence is eligible for reuse only when the corrected
simulation gate still selects the same survivor.

The same rerun also normalizes the baseline Memory/TX composition adapter's
unlabeled property at `memory_tx_candidate_adapter.sv:87`. Its source
location and the native assertion message identify the registered check.
An unrecognized simulator stop remains invalid.

The recovery workflow divides old shards 1, 4 and 19 by mutant because
their first-pass jobs ran substantially longer than the other shards.
Each record retains its original shard and evidence lookup. The hosted
parallelism, applicable workload matrix and per-command limits stay fixed.

Shard 1 reached its five-hour hosted job limit. GitHub retained 73 of its
76 opaque records and failed while packaging the detailed artifact. The
recovery matrix reruns all 76 configurations to preserve the supporting
evidence. Memory/TX jobs in this shard are divided further by profile and
latency. This changes only the grouping of the original invocations.

The recovery run also exposed the frozen designer Memory/TX reset check's
`RESET` report from the driver file. The parser recognizes this existing live
behavioral check. The attribution rerun uses run 49181381292 and repeats
configurations with unattributed `RESET` reports. Other unresolved
simulation terminations retain their invalid status and supporting evidence.
