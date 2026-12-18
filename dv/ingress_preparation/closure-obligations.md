# TM18 closure registry

This supplement retains the original freeze and both coverage refinements.
Required directed (D), independent random (R), random increment (R minus
D), and combined (D union R) are distinct sets. All stimulus in a category
must pass its checker before a sample can contribute. The component
reader enforces the named [component coverage registry](coverage-registry.md)
in SV. The original obligations remain part of that acceptance. The final
368-case campaign passed every registered obligation in both profiles.
[Execution record](execution.md) · [Per-family ledger](coverage-checkpoint.jsonl)

| Identity | Configuration and category | Sampling condition and reachability |
| --- | --- | --- |
| CAP-BASE | Primary, small D+R | First capture into an empty FIFO, old pop, simultaneous traffic. A full exchange requires old depth two, independently required pop and accepted replacement. |
| ADM-BASE | Primary, small D+R | Admission uses checked decisions, old and prefix availability and same-edge physical returns. Declared demand is absent on invalid routing or length. |
| CLEAN-BASE | Primary, small D | Observe the zero-cell completion and deferred-grant neighbor as separate choices. Primary also requires the four-mark rejection and limit-2/limit-4 deadline pair. |
| STATUS-CAPACITY | Primary D | Aligned two-cell finals and younger one-beat dispositions establish all eight entries, two simultaneous completion writes, and an ordered full exchange. |
| OVERLAP-BASE | Primary, small D | Checked write, publication, and TX retirement on their actual action edges. A publication cannot retire its own cell on that edge. |
| RESET-REUSE | Primary, small combined | A prior live address, descriptor and tag recur after sampled reset and at least one common valid byte changes. Both writes must have passed the input-derived check. |
| ADM-PREFIX | Primary, small D/R/combined | Cross reason, prefix ordinal, old and prefix resources, scan origin and same-edge returns. |
| DYN-SHARED | Primary, small D/R/combined | Shared remainder, protected crossing, alpha numerator and integer remainder use checked prefix accounting. Protected-only admissions do not apply alpha rounding. |
| CAP-STAGE-STATUS | Primary, small D/R/combined | Observe exchange and decline independently at capacity, status wrap and two actual simultaneous completion marks. The audit records exclusions with service and writer bounds. |
| FMT-LIFETIME | Primary, small D/R/combined | Join the malformed phase and assigned cells at mark to physical reclaim, completion and observed drain order. Reset cancellation is distinct from drain. |
| WRITE-PUBLISH-RETURN | Primary, small D/R/combined | Cross actual write, publication, TX return and cleanup. Small has at most three return lanes. Primary five-lane contention has a checked trigger. |
| ECN-CREDIT | Primary, small D/R/combined | Pre-edge H relative to threshold for each codepoint. Only TX cell return or completed abort decreases H. Physical abort reclaim without done leaves H unchanged. |
| RESET-PHASE | Primary, small D/R/combined | Cross interrupted owners, writes, queues, cleanup and drain with later checked identity/data reuse. Use independently checked phases and reusable owners. |
| E2E-PACKET | Primary, small directed | Check independently bound FIFO order and capture-derived payload, holds, first/final metadata, repeated tag and descriptor reuse, reset stale data and drained ownership. |
| STORAGE-DIRECTED | Primary/small × L=1/2 directed | Keep the positive storage scenarios and all three faults per configuration. The independently supplied RAM preload contributes no ingress timing bins. |
| TM20-COMPOSED | Primary/small × L=1/2 production | Bind production interfaces and audited monitors alongside the ingress and packet scoreboards. The composed checks and substitutions are listed in the [TM20 plan](qualification-plan.md#production-binding-and-substitution). |

The original positive and negative fixtures remain in the case registry.
The two profile-independent component campaign sets each run all five
workloads on seeds 17, 31, 53, 71, 97, 131, 193, and 257, with at least
4,096 checked RUN edges and a cold seed-17 replay per workload. The setup
policies sample additional alpha values, including 0, 1 and 255. Cross
omissions cannot be justified by generator limitations.

The executable registry retains the original measured subset and gives
each added identity an exact profile and category. The registered
coverage case fails on each present gap and saves
`component-coverage.jsonl` beside the checked trace index. The
`closure_hazards` supplemental random workload does not replace any of
the original workload/profile/seed cells or cold replays.
