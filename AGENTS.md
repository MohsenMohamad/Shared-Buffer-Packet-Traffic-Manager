# Repository working agreements

Implement the traffic-manager contracts in `docs/spec/`. Use `docs/spec/README.md` to locate the relevant contract and `docs/implementation/plan.md` for task dependencies. Read applicable task guidance nearest the files being changed. The active
design uses the multi-egress contracts and public declarations.

## Work boundaries

- Complete one cohesive task with its tests, documentation and evidence. Routine edits, local builds, disposable tests and fixes within that task are authorized; continue through failures caused by the change.
- Preserve external behavior and the independent verification contract. Explain a material contract change in the PR and update affected tests/docs together. Never weaken a check simply to make it pass.
- Use the open-source toolchain. Implement and isolate an unsupported check with its reproducer, expected result and truthful status; continue work that does not depend on that capability.
- Avoid unrelated rewrites and new frameworks. Use existing commands and conventions. Keep upstream licenses and required attribution intact.

## Verification and delivery

Run checks appropriate to the changed behavior. Record exact commands, profiles/seeds and outcomes under the [durable evidence policy](docs/documentation.md#durable-evidence-for-new-work) and summarize material qualifications in the PR. `make repo-check` checks the repository contract only. A missing executable, empty test selection, ignored construct, timeout or unavailable capability cannot produce PASS. Keep production RTL, testbench, formal and synthesis source lists separate.

Keep build outputs in ignored directories. Preserve important decisions in a short topic-specific decision record; record failures and bugs as described in "Failure capture" below. Add a compact task handoff only when work actually remains, naming the current revision, known facts, blockers and next command. Do not accumulate conversation transcripts or per-agent diaries.

Use technical branch/commit/PR names such as `feat/cell-pool` and `fix(queue): preserve head on simultaneous replacement`. Comments explain behavior and constraints. Do not add generated-by banners, tool signatures, assistant coauthor trailers or conversational provenance. Do not fabricate authorship, credentials, results or dependency provenance.

Do not push directly to the default branch, merge PRs, rewrite shared history or change repository access settings as part of implementation. Prepare a reviewable change; the maintainer controls integration. Check the current base revision before starting dependent work.

## Failure capture

Before repairing an unexpected failed check, including designer smoke,
simulation, assertions, formal counterexamples and ad-hoc runs, preserve the
failing source (commit or base plus patch), command/configuration/seed, stimulus
and failure output. Capture before classifying. Finished runner cases save raw
captures in ignored run storage. Preserve equivalent evidence manually for ad-hoc
or interrupted runs and save any inputs the automatic capture misses. Before
cleanup, apply the [durable evidence policy](docs/documentation.md#durable-evidence-for-new-work).

Give every capture a disposition: `rtl-defect`, `verification-defect`,
`specification-ambiguity`, `tool-environment` or `unresolved`. Capture tool/build
errors too; classification must not decide whether evidence is retained.
Confirmed RTL defects also get a short `docs/bugs.md` entry with root cause,
fix and detecting before/after regression. Group repeated failures by diagnosis
and preserve the case identities needed to distinguish and replay them.
Expected detections from deliberate faults remain separately labeled. Do not
count syntax/compile errors or mutations as discovered RTL bugs, and do not discard
an unexpected failure because it was easy to fix or found by the RTL author.
See [capture contents and limits](verification/failures/README.md).

## Hosted CI iteration

Keep implementation PRs draft while iterating and batch meaningful changes.
Run affected local checks before pushing. Use `python3 tools/check_repository.py`
and `python3 tools/check_light.py` for toolchain-independent checks.
`make lint` retains its Verilator meaning.

Tier 0 runs repository checks on ordinary draft updates. Use `smoke-ci` for
Tier 1 smoke and `affected-ci` for Tier 2 affected qualification. Ready PRs
select Tier 2 by default. Use `full-ci` when complete Tier 3 regression is
required. Main pushes and manual complete runs still execute Tier 3. See the
[hosted CI policy](docs/spec/automation.md#hosted-iteration-policy).

Hardware changes must update the applicable tier and dependency registration
in [verification/ci-suites.json](verification/ci-suites.json) in the same PR.
This applies to blocks, hosted campaigns, CI jobs, executable matrix entries
and their dependencies. New campaigns must follow the
[registration procedure](docs/spec/automation.md#register-a-campaign) and
demonstrate selection, execution and summary behavior. An existing campaign
extension may inherit its registration when the scope and dependencies still
apply.

## Behavioral verification language

Keep behavioral verdicts in live SystemVerilog UVM scoreboards, assertions
or the formal harness at the appropriate boundary. A model too complex for
SV may supply expectations through C/C++ DPI-C. The SV scoreboard compares
observations and owns the verdict. Python may generate stimulus, run tools
and render results. It may propagate tool status and reject missing execution
or completion. It may never compare DUT transactions, reconstruct observed
behavior for acceptance, qualify faults from traces or enforce functional bins.

## Code Review Rules

- Check readability: descriptive names, separated statements and state transitions, manageable functions, and explanations of non-obvious invariants.

- Review reservation/physical ownership and simultaneous updates against pre-state admission plus merged deltas; flag leaks, double frees and premature reuse.
- Check that reference data originate from observed handshakes and that trace/status assertions are independently cross-checked.
- Check the actual scope of verification evidence. Local proofs, two-state simulation and positive pre-layout slack must not be reported as broader validation.

## PR descriptions

Write the description the way an engineer would explain the PR to a
colleague in two minutes. Choose whatever structure fits this PR.

- Start with what changed and why, in plain words.
- Keep it short: most PRs need under 30 lines. Longer only if the reviewer
  truly needs it.
- Use a table only when comparing numbers or listing check results.
- No provenance narrative, read audits, process history, restated prompts
  or defensive wording ("does not establish", "retains its scope").
- State what passed, what failed and what is still open, plainly.
- Put SHAs and links at the end, not in the prose. Details belong in the
  linked report or CI artifacts.

## Separate RTL and independent DV ownership

RTL and independent DV have separate owners, branches and PRs. Work on one
active task at a time; completion does not automatically hand over to another
role. Audits remain read-only. The task cards link here rather than restating
or overriding this workflow.

- RTL owns production `rtl/`, embedded designer assertions and designer smoke.
  New smoke lives in `dv/designer/` with separate registration.
- Independent DV owns `dv/` except designer smoke; `formal/` harnesses,
  assumptions, covers and mutations; verification suite/source/requirement/
  coverage registries; and their runner handlers and CI selections. Coordinate
  production source membership with RTL; setup inputs remain tooling ownership.

### Preparation, implementation and independent qualification

1. Prepare independent verification first from specifications and public type/port
   declarations. Preparation never discovers, reads or runs target or dependency
   RTL implementations. Freeze and commit expected behavior before auditing any
   retained oracle/checker for reuse. Preparation merge establishes no hardware
   acceptance.
   Establish the allowed-file boundary before the first repository read,
   including preflight and provenance. Use the published requirements-only
   catalog and a projection containing only individually reviewed public
   contracts, declarations and necessary tooling. Validate transitive reads,
   including doctor. Use refs-only queries or CI metadata fields for branch,
   revision and check identity. Full PR descriptions, comments, author reports,
   prior results, archive links and broad file searches are outside the
   preparation boundary. If a connector cannot limit its response, use a
   scoped alternative or record the blocked lookup. Record unexpected
   exposure and its order relative to freeze.
2. Start a fresh RTL task after preparation. RTL never reads independent DV
   models, checkers, tests, sequences, harnesses, mutations or implementation
   reports. Its handoff contains commands, public APIs, source identities and
   bounded symptoms only, without private vectors or verification code.
3. Independently qualify the actual new RTL source against frozen expectations.
   Production DV may inspect NEW RTL for binding, coverage, formal, mutations and
   debug, never to choose expected behavior. Only DV changes expectations, with
   contract justification. Retain provenance for any audited reused checks.
4. Validate the RTL candidate before RTL merge. Combine named RTL and DV commits
   in an isolated worktree; record both commits, the combined tree and any merge
   resolution or dirty diff. Never copy another owner's code into a PR merely
   to run tests. Repairs to unmerged RTL remain on its RTL PR; defects in merged
   RTL get a separate fix PR. Follow candidate qualification with exact merged-
   source confirmation. Only passing independent qualification establishes its
   stated acceptance scope.

### Verification-preparation acceptance criteria

- Derive byte order, fixed unbackpressured memory response timing, metadata,
  ownership and external retirement from contracts and observed actions/writes.
  Distinguish legal environment assumptions, DUT guarantees, policy and timing.
  Maintain a risk/check/cover matrix without driver handles, DUT cursors/free
  counts or copied implementation logic as expected answers.
- Hand-check latency/depth, complete issue/response/retirement equations, all
  final keeps, word/cell/maximum boundaries, fragmented chains and duplicate
  tags. Permit contract-legal atomic event batches, including reserve/first
  allocation/write/commit, while rejecting same-edge returned-ID reuse.
- Qualify each critical detector with its own missing, wrong and duplicate
  events, missing final output/completion and leaks; legal neighboring traces
  pass. Selected detector removals and wrong model deltas must fail their
  intended self-tests rather than crash or trigger an unrelated alarm.
- Generate bounded replayable sampled transactions for exact-capacity stalls,
  response+issue+retire, final-beat holds and early reuse. Sweep supported
  latency/depth/cell/length boundaries. Cross-check hand-derived bytes/lifetimes
  and independent conservation equations. Test only contract-valid tag-renaming
  and unused-lane invariants; do not require unsupported ID/timing invariance.
- Qualify reset at dispatch, pending-read, full-FIFO, partial-cell, cell-final
  and packet-final boundaries. Preserve array contents, reuse IDs/tags with
  distinctive new bytes, and reject stale response output/credit. Tie reset
  width, initialization and new-work timing to the published contract.
- Prepare actual SV/UVM stimulus, passive edge sampling, independent checking,
  assertions and observed bins through P07 infrastructure. Qualify legal/corrupt
  signal or sealed-monitor replay, missing/duplicate/mixed-cycle samples,
  omissions, missing triggers and nonempty shutdown. Plan F01-compatible FP-TX
  safety/progress assumptions and covers separately.
- Register distinct oracle/bench qualification and future DUT execution in the
  existing runner with exact commands and source lists. Preparation compiles
  public declarations/packages and DV infrastructure only, never inherited
  production lists or dependency regressions. Missing implementation and empty
  selection must be explicit non-success, never oracle PASS. Review parameter
  rejection and the absence of memory response backpressure.
- Retain executed preparation results, observed baseline bins, exact commands
  and detector qualification, with no unexplained critical oracle failures.
  Production tests, performance, formal proof and DUT coverage remain NOT_RUN
  during preparation. Production qualification requires observed mandatory bins,
  exact-source execution, at least three random seeds per applicable component
  profile plus replay, and complete transaction/resource accounting at shutdown.

Capture unexpected failures before repair and classify afterward under the
failure policy above. Intentional negatives use isolated fixtures, never fake
repository captures or capture opt-outs; real failures remain captured even
when output is outside the repository. Enter confirmed future RTL defects in
`docs/bugs.md` immediately with a reproducer, then root cause, fix and independent
before/fix/retest evidence. Model/tool defects and planted faults are not natural
RTL discoveries; there is no bug quota.

Use the prepared environment and run `make doctor` on current main before
tool-dependent checks. On failure, report the precise mismatch; do not run setup,
rebuild/install/download tools, edit locks/stamps or bypass validation. Continue
only independent work.
