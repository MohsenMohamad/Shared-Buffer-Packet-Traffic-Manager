# TM20 production qualification plan

The evidence boundary remains the original TM18 freeze plus its maintainer
scope revision. Pin the production checkout, observer binds and frozen
registry before running. Production RTL, mutations and proofs are NOT_RUN
in TM18.

| Property | Assumptions to discharge | Intended guarantee and non-vacuous cover |
| --- | --- | --- |
| FP-ALLOC | Legal old owners on each physical return lane. Separate memory command enables. | Old-free set gives legal unique IDs, with no same-edge returned-ID bypass. Cover contention, full credit demand and five distinct primary returns. |
| FP-DESC | Sample actual grant destinations and queue appends. Allow any legal ID. | A descriptor has one live owner through abort or accepted final retirement. Cover exhaustion, repeated tags and next-edge reuse. |
| FP-CREDIT | Admission consumes pre-edge resources. Prove actual release causes in composition. | F = U + R, assigned + F = capacity, U + sum(held) = capacity. Reclaim alone keeps H. Cover reserve/write/return collisions, U=0 with credited write and a shortage that ignores a same-edge return. |
| FP-TX | Preserve actual binding, RAM issue, slot capture and output controls, fixed L and legal address ownership. | One available reservation per issue, exact due destination, six conserved slots, stable holds and accepted final release. Cover full slots with due capture, retirement, write and another port's issue. |
| FMT-06 cleanup | Hold only the published control and legal input assumptions. No favorable resource timing, arrivals, scheduler choices, sink readiness or source progress. | From mark m with k assigned cells including a coincident committed write, prove completion by m + 4×max(1,k) in both profiles. Prove rotation, grant intervals, ordered reclaim, one release and no second deferral. Cover isolated deferral, new marks during deferral, four primary contenders, multi-cell reclaim and arbitrary sink stalls. |

For a compositional FMT-06 proof, expose a transaction from RX containing
the actual mark and committed prefix size and one pending/reclaim/done
state per physical lane. Prove against production that every modeled
mark equals an observed abort, that k includes the coincident accepted
write, that ownership persists until done/reset, and that new marks cannot
bypass registered visibility or lane pending capacity. Prove RR grants,
return acceptance, no premature releases, and bounded regrant against the
real interface. The control abstraction must allow arbitrary timing of
every legal additional mark and every TX return, input gap, malformed
frame and sink stall. A tighter admission restriction used to justify a
deferral must be proven from the real capacity and prefix/queue rules.
Discharge each abstraction in the enclosing proof. Reset cancels the
epoch. If production always completes on the last reclaim, prove deferral
unreachable and reach immediate, multi-cell, and contended completion
covers. Deferred choices remain mandatory TM18 oracle fixtures.

## Production binding and substitution

TM18 completed the standalone active/passive qualification of the pool,
link/RAM and physical sink agents. The component fixture uses native
responders for legal caller transactions. The directed storage fixture
uses controlled RAM preload and read/return witnesses. Those fixtures and
their acceptance tests are part of the completed TM18 campaign.
[Execution record](execution.md) · [Coverage audit](coverage-audit.md)

TM20 binds the independent observers to the actual production ingress,
pools, queues/scheduler, Memory/TX, RAM ports and egress. Use passive agents
on production-driven pins. Sample actual old-free IDs and rank offers,
admission, writes and append, both independent lookups, publication and
binding, read issue and due-slot capture, accepted egress transfers, and
TX and abort return lanes. Derive physical TX returns from accepted finals
and check cleanup against observed marks and releases. The sink may drive
legal readiness while its monitor samples the actual transfers.

Qualify the external untagged RAM substitute and each matching composed
store at primary and small × L=1/2. Verify distinct-address concurrent
read and write, the due data and slot association, bubbles, reset and
reuse. Audit the production monitors before relying on their observations.
The composed workload, mutation, timing and all-futures FMT-06 gates
below are TM20 qualification. [Ingress boundary](../../docs/implementation/ingress-boundary.md) · [Implementation plan](../../docs/implementation/plan.md) · [Approved scope revision](scope-revision.md)

## Composed execution

Compose real RX, pools, queue/scheduler, Memory/TX, RAM and sink at primary
and small × L=1/2. Audit the existing TX monitors for independent inputs,
visible slot operations, reset and error alarm evidence before reuse.
Supplement them with the input-derived packet scoreboard. Cross issue,
due capture, slot/credit ownership, full-slot retire/no bypass, independent
link lookups, publication/pop overlap, actual packet transfers and all
physical returns with ingress grants, aborts, arbitrary stalls and reset.

Run mixed, scarcity, malformed, contention and reset_reuse for seeds 17,
31, 53, 71, 97, 131, 193, 257, 269, 307, 353, 401, 457, 503, 557, 601,
653, 701, 751, 809. Require at least 8,192 RUN-active edges per seed,
cold seed-17 SV replay, and seed 907 for 65,536 contention edges, per
configuration. All runs finish outstanding sources and drain.
Run PERF-01 primary aligned workloads at each latency, with 2,048 warm-up
edges and 9,216 scored edges. Require one capture and one transfer per
port on every scored edge and exact final accounting. Retain the frozen
permutations, small comparison, PERF-02 shaping/stalls/incast, and primary
held-final release and beat-130 abort cases.

## Mutations and proof acceptance

Inject old-free reuse and rank holes, wrong reserve/delta, direction and
array masks, wrong final write/link/mark, premature or missing abort
release, extra deferral, stale reset/capture, queue order and early/late
offer and return faults. Require the intended named alarm and earliest
detectable edge. Save each activating input and clean neighbor. Unreached,
crashed, timed-out and unrelated first failures do not qualify.
Record every proof assumption, abstraction and discharge, exact source,
mode, bound, induction outcome, and reached covers. Keep liveness fairness
out of safety and FMT-06. A proof with empty activity gives no credit.
