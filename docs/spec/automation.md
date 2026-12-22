# Automation and run evidence

Recommended starting tiers:

| Tier | Contents | Trigger |
|---|---|---|
| Smoke | Directed vertical path, queue collision, short reset, CSR handshake and a few constrained-random seeds | Integration change |
| Control proof | Fast local invariants and reachable covers in the smallest production-module proof configurations | Control RTL change |
| Functional regression | Full directed matrix plus at least 20 diverse seeds/configuration for the main functional profiles; expand based on coverage gaps | Longer scheduled/manual run |
| Parameter regression | Focused scenarios for every required profile | Parameter/interface change and delivery |
| Traffic benchmark | Recorded workloads, stable configurations and reference-policy comparisons | Performance change and delivery |
| Implementation | Mapped synthesis/STA for the primary and small profiles under matched analysis conditions | Microarchitecture change and delivery |

Seed count is a starting execution budget, not evidence of completeness. Record packet/cycle counts and distributions. Serial execution and bounded worker pools are supported. Size parallel work to measured memory and CPU limits.

Each run stores test name, seed, configuration, RTL/bench revision, simulator/UVM version, command, start/end times, result category, first failure and artifact paths. A regression distinguishes functional assertion failure from timeout, license exhaustion, missing executable, malformed input and report-generation error. Tool failure is not a functional PASS or FAIL.

Waveforms should be generated on a failing rerun with the identical revision/seed/configuration. Preserve transaction traces around the first meaningful failure rather than uploading every raw waveform to an LLM.



## Stable command interface

Use `make doctor`, `make repo-check`, `make lint`, `make test-unit`,
`make test-uvm-smoke`, `make formal-smoke`, `make synth-smoke` and `make ci`
for repository and toolchain gates. `make multi-egress-declarations` checks
both profiles and both read latencies. See the
[fixture migration map](../implementation/multi-egress-contract-migration.md)
for the declaration and frozen pool gates.
`make multi-egress-pools-preparation` runs independent pool replay on both
profiles. `make multi-egress-pools-candidate` requires a production adapter
and exact candidate source identity. Unimplemented actions exit nonzero with
NOT_IMPLEMENTED. An unbound candidate exits nonzero with NOT_RUN.

`make repo-check`, `make lint`, `make test-unit`, `make test-uvm-smoke`, `make formal-smoke`, `make synth-smoke` and `make ci`. P01 adds functional `make regression` selection. P02 adds `make formal-rtl` for production-module proofs; `make formal-smoke` retains its capability-fixture meaning. Later tasks add `make coverage`, `make benchmark`, `make synthesis` and `make sta`. Commands take explicit configuration/test/seed options through the common Python runner. Until implemented, a command fails with NOT_IMPLEMENTED; it never reports an empty PASS.

`make repo-check` validates repository documents, requirement data and the raw
artifact rule for tracked worktree changes. Hardware is checked by the separate
tool-capability and subsystem jobs.

Each case writes a JSON manifest containing schema version, UTC times, test/seed/profile, source revision and dirty state, source/dependency/constraint digests, tool versions, argv, result, first failure and artifact paths. Result categories are PASS, FAIL, TIMEOUT, INCONCLUSIVE, UNSUPPORTED, TOOL_ERROR, NOT_RUN and NOT_IMPLEMENTED. Only executed checks can produce PASS. A nonzero tool status, UVM_ERROR/UVM_FATAL or missing completion marker cannot be silently reclassified as PASS.

Use a separate build directory per tool/profile/feature-set. A passing cache from another source revision or feature set is not evidence. Bound subprocess timeouts and parallel compilation. Retain stdout/stderr and transaction traces; collect FST/VCD on failing reruns with the same revision, seed and profile.

GitHub Actions may run the same open-source commands on hosted Linux runners. Core commands must also run in the cloud development workspace. CI does not require an LLM key, a hardware server, a GUI or a container daemon.

## Durable versus execution evidence

Follow the [durable evidence policy](../documentation.md#durable-evidence-for-new-work)
for run output and published evidence. Runner failure records and patches live
under `.build/runs/failures/`, covered by the existing CI run-artifact uploads
after both success and failure. For incomplete or ad-hoc work, follow the
[manual capture instructions](../../verification/failures/README.md#interrupted-or-ad-hoc-runs).

The pinned Slang frontend is used for synthesis and formal. `make formal-symbols` qualifies explicit
fixed/time-varying inputs, source guards and missing-stability negative controls.
`make frontends` qualifies independent current-stack language and memory checks.
Consumers validate the shared installation and never invoke setup. See the
[operational guide](../implementation/toolchain.md) for capability commands.


## Hosted iteration policy

Repository contracts, requirements and documentation checks, Python unit tests
and syntax checks run in every tier. Preparation validates a pinned
installation once whenever hardware checks are selected.

| Tier | Trigger | Execution |
| --- | --- | --- |
| 0 | Ordinary unlabeled draft updates, allowlisted prose-only updates, and unrelated label events | Repository and lightweight checks |
| 1 | `smoke-ci` or manual `ci_tier=smoke` | Tier 0, validated toolchain, lint, public declaration/elaboration and representative registered designer checks |
| 2 | `affected-ci`, ready-for-review, substantive ready PR updates, or manual `ci_tier=affected` | Capability checks and each selected complete block campaign, including its registered designer and integration checks |
| 3 | `full-ci`, main pushes, or a complete manual dispatch | Every normally registered campaign, with all original profiles, workloads and proof settings |

The highest request label wins. Labels persist across pushes. Unrelated label
events have their own concurrency group and cannot supersede a requested run.
A normal PR event can supersede its prior run. Manual runs and main pushes
keep independent run IDs. The only whole-PR cosmetic path is root `README.md`.
Block reports alone leave the affected block campaigns unrequested.

Dedicated Memory/TX requests require the complete Memory/TX matrix, both
registered native comparisons and the final gate. Explicit candidate and
composed-scheduler inputs retain their registered routes. Native-only A/B/C
and historical archive replay keep their original applicability. An ordinary
main push does not request the historical final review.

Manual `ci_tier` choices `ingress-simulation`, `ingress-native`,
`ingress-performance`, `ingress-formal` and `ingress-mutations` each select
one group of registered production ingress gates at the dispatched DV commit.
The gates use the production commit pinned in the TM20 registry. These runs
publish `partial-ingress-summary`, use independent run IDs and cannot be combined
with other qualification routes. The simulation artifacts report checked execution
and observation collection separately from the functional coverage verdict.
All complete qualification gates and coverage obligations still apply.

The scoped simulation splits the two primary configurations that reached the
90-minute limit into alternating seed cohorts. Directed and extension workloads
are divided in registered order. Exact replays stay with their baselines, and
both partitions feed one frozen SV coverage comparison per configuration.
`ingress_split_only` limits the dispatch to those two configurations.
`ingress_observation_run` instead compares their checked observations from a
prior unpartitioned run and validates the archived DV, RTL, and case identities.
`ingress_native_configuration_only` selects the legal configuration workload
for each registered native configuration. Its coverage report retains the open
points and verdict of the targeted review.

### Register a campaign

Register each hardware block, hosted campaign, job and executable matrix
entry in [verification/ci-suites.json](../../verification/ci-suites.json).
An existing campaign can add cases under its current registration when its
scope and dependencies still apply.

1. Register its source manifests or scoped dependencies. Add cross-block
   relationships under `integrates` and designer relationships under
   `observes`. Bare prefixes and directory scopes can match future
   files. Concrete filenames, manifests and public targets must exist.
2. Add standalone hosted jobs under `jobs`, or add reusable executor
   entries under `gates`, `smoke` or the existing composed route.
   A standalone job uses the policy job selection and belongs in
   `full-ci-summary`. Mark each reusable execution selector with a
   `campaign-*` step ID. Keep the actual commands in the workflow.
3. Classify other workflow jobs and matrices in `_execution.workflows`.
   Register shared capabilities, dedicated routes and local Make targets
   explicitly. A public Make target can inherit its campaign's scope.
   Internal Make helpers use an underscore prefix. Individual test cases
   and data-driven shard contents inherit the enclosing campaign.
4. Run `python3 tools/check_ci_registration.py` and demonstrate correct
   selection, execution and summary behavior. The same check runs in
   Tier 0 on every PR.

The policy checks the complete Git merge-base diff and both revisions'
registrations. It checks production include resolution and treats private
verification sources as opaque registered inputs. Shared or unknown impact
promotes an affected qualification request to Tier 3. A registration change
also selects Tier 3 and includes proposed additions alongside the existing
mandatory scope. To remove or replace an obligation, first land a reviewed
decision and its exact obligation key under `_execution.migrations` on the
base. An introducing PR cannot approve its own removal.

Ingress preparation remains a separate fixture gate. The production route
rejects an unregistered RTL revision as `NOT_RUN` before elaboration.
Tier 1 uses representative cases when scope is uncertain. A manual affected
dispatch compares the dispatched commit with the checked-out `origin/main`.

### Maintainer setup

Create the repository labels `smoke-ci`, `affected-ci` and `full-ci` to enable
explicit PR requests. Keep `repository / repository-contracts`,
`repository / python-unit-syntax` and `full-ci-summary` stable. The summary
checks the individual expected matrix jobs, distinguishes requested and
unrequested suites, and reports run durations and queue times when GitHub
supplies them. A successful light or smoke result reports its scope.
Request a complete run when required for integration approval.

Failed or cancelled jobs leave the validated producer handoff available for
one day. A failed-job rerun uses the original name and attempt from the
successful producer, and each consumer validates the installation again.
After every requested job succeeds, cleanup checks the original artifact
identity before deleting the handoff. See
[toolchain handoff and retries](../implementation/toolchain.md#ephemeral-handoff-cleanup).
