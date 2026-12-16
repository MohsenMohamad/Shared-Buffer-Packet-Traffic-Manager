# TM18 independent expectations

The source manifest in [projection.json](projection.json) pins the approved
main tree and each extracted input. This freeze was derived before any
retained-checker or verification-code audit. Changes to an expected result
require a cited requirement, its failing sampled trace and a legal neighbor
in a later commit. The original commit stays in branch history.

## Sample order

1. Asynchronous assertion suppresses actions and cancels the epoch. Sample
   E1 and E2 low, then E3 high for initialization. Sample E4 RUN commit
   and E5 first active edge independently. Reset preserves payload RAM.
2. Derive activity, old ready/head/staging/cursor eligibility, old-free ID
   sets, old publication and status head. Observe the whole pre-edge batch.
3. Pop the pre-edge ordered status head and consider the old capture heads
   in cyclic order. Check actual dense decision lanes, grant-rank holes and
   the physical destination independently. Recompute protected/shared
   credit from each successful prefix. Capture becomes visible next edge.
4. Grant the old write and cleanup heads independently. Check the optional
   staging exchange against the actual accepted write. Permit an abort's
   own old prefix to write or cancel, then derive the cleanup chain from
   what actually committed. Accept legal old-free IDs before correlating.
5. Compare publication one edge after final write using publication-edge
   old H. Compare actual append and complete the status record for next
   edge. Merge all credit returns exactly once. Recompute the settled
   view from descriptor lifetimes and the independent cell ownership map.
6. Check each permitted option's consequences before crediting a bin.
   Do not turn an allowed option into a required observation on one
   production implementation.

The capture key is epoch, physical ingress and first-capture sequence.
External TLAST closes capture framing. Only the serviced TLAST closes
service framing. Status uses its ring slot and capture key, so it survives
descriptor reuse. In composition, output expectations must come from the
same captured payload and independently observed binding, never from RAM
read data or driver transactions.

## Hand-derived edge tables

Times are relative to the trigger. Unless otherwise specified all queues
have static limit C, the capacities are C=16 or 1024, and all policy and RUN
settings have already settled. A denotes assigned physical cells; D is
the old free descriptor count. H contains only nonzero queues.

### Rotated batch and delayed publication

Use lane 0 with valid last and raw destination 255 and length 0, lane 1
with 65 bytes and destination/class 0/0, both tag 7. The lane-1 byte at
absolute offset b equals b. Subsequent lane-1 metadata may be all ones.

| Edge | Pre-state | Required action | Post-state |
| --- | --- | --- | --- |
| t | Empty capture FIFOs, cursor 0 | Capture both headers, no service | Both depths 1, unchanged pool |
| t+1 | Both heads eligible, U=C, D=N_DESC | Lane 0 BAD_ROUTE, lane 1 grants 2 via decision lane 1 and rank 0 | Cursor 1, U=C−2, R=2, H0=2, D=N_DESC−1 |
| t+2 | Lane 0 status ready, lane 1 assembly | Exactly one BAD_ROUTE pulse on lane 0 | Lane 0 status empty |
| t+8 | Lane 1 first cell completes | No write of that new cell | One old-head candidate next edge |
| t+9 | Old completed cell, new final beat in capture | Write bytes 0–63 to old-free cell 5. Service the final 1-byte beat | A=1, R=1, U=C−2 |
| t+10 | Final cell eligible | Write byte 64 to old-free cell 2 and append 5→2 | A=2, R=0, publication pending |
| t+11 | Old-H0=2, threshold 2, original ECN 01, enabled | Publish descriptor with head 5, cells 2, length 65 and mark | Status ready, no synchronous completion bypass |
| t+12 | Ready status head | Lane 1 COMMITTED | Status empty |
| t+13 | Descriptor live, cells [5,2] | Legal caller retires cell 5 only | Cell 5 free, descriptor live, U=C−1, H0=1 |
| t+14 | Descriptor live, cell [2] | Legal caller retires cell 2 and descriptor | U=F=C, H0=R=A=0, all descriptors free |

The capture at t includes beat 0. Capture beat b on t+b, service it on
t+b+1. The t+9 row therefore consumes beat 8 while allocating cell 5 from
the already closed first cell. The legal route neighbor uses destination
0 and class 0. The 60-byte neighbor closes its only cell with keep 0f.

### Dynamic floor and precedence

Small, M=0, H0=0, A0=64, n=2 for length 65, D>0. Reach U=10 with two
other committed 192-byte owners on queues with A=4096. For U=9 add a
60-byte owner on another queue with A=4096. Do not use counter deposits.

| Old U | S after reserve | floor(64×S/256) | Required outcome | Settled U before returns |
| --- | --- | --- | --- | --- |
| 16 in empty policy test | 14 | 3 | Fits permanently | — |
| 10 | 8 | 2 | Grant | 8 |
| 9 | 7 | 1 | Temporary QUEUE_LIMIT | 9 |

A0=0 at M0=0 is permanent QUEUE_LIMIT even when D=0 or U=0. A0=64 in
either shortage selects NO_DESCRIPTOR before NO_CELLS and NO_CELLS
before temporary QUEUE_LIMIT. Cell or descriptor returns on that edge
cannot change the reason. With one credit left the one-cell legal
neighbor can proceed later in the same rotated batch. A primary static example uses 42 reservations of 24 cells and one of
15 cells, leaving U=1 and free descriptors.

For a protected crossing use H0=1, M0=2, n=2. The first requested cell
uses protected credit and the second increases E by one. For M sum=C
from empty, every x>0 is permanently impossible even with alpha 4096.
The x=0 neighbor can fill the target minimum at U≥n and D>0. The largest
configured multiplier and shared starting capacity are 4096 and 1024,
so an intermediate must represent 4,194,304. Post-reservation S may be
less. Use 64-bit arithmetic throughout.

### Zero-cell abort and cleanup choice

Trigger legal length 60 with keep 00 and no TLAST. Mark at m. The admitted
first beat still consumes one descriptor and one reservation. No staged
or written cell exists and the status remains unready.

| Config | Old pending work | Edge | Required event | Pool and status after |
| --- | --- | --- | --- | --- |
| Primary | Four marks, cursor 0 | m+1 to m+4 | Grants 0,1,2,3, each done | One full credit and descriptor per grant, zero cells returned |
| Small | One mark, cursor 0 | m+1 | Grant 0, immediate completion allowed | Done releases full credit and readies FRAME_ERROR |
| Small | Same | m+1 | Grant 0, safe deferral allowed | No pool action and no status completion |
| Small | Deferred 0, no other mark | m+2 | Grant 0 and done | Full release, including if drain remains pending |
| Small | Deferred 0, lane 1 marks at m+1 | m+2, m+3 | Grant 1 then grant 0 and done | Lane 0 done within m+4 |

An actual grant of a same-edge aborting old prefix advances write rotation
with either decision. If a frame had chain [5,2] before mark m and no
coincident write, its first cleanup grant returns 5 and looks up 5→2.
Last reclaim returns 2 and releases n once if done. An eligible prefix
commit to old-free 7 on m extends the chain to [5,2,7] and fixes k=3.
Cancellation leaves [5,2]. A write for a different frame must commit.

## Suites and checked obligations

| Family | Trigger and required checked bin | Named checks or planned checks |
| --- | --- | --- |
| Header and framing | First metadata with repeat tag, later poison, raw route/class 0/last/first-invalid/255, lengths 0/59/60–72/max/max+1/65535, every legal length, each final keep, every error phase | ADMISSION_RESULT, SERVICE, ASSEMBLY, WRITE_BYTES, ABORT_MARK |
| Policy | Reason × descriptor/cell availability, permanent vs temporary, static L below/equal/above, min sum 0/partial/full, E crossing × alpha 0/1/64/255/256/257/4096, zero shared, exact floor and widened product | ADMISSION_RESULT, SETTLED_POOL |
| Prefix | Physical rotation/hole/wrap, same/different qid, reject/grant/empty, first reject, rank × outcome × same-edge returns, single remaining descriptor or credit | ADMISSION_ORDER, NEXT_CURSOR, RANK_FREE, RESERVE_COMMIT, CELL_OLD_FREE |
| Capture and status | Depth × full exchange/decline, old-pop/new-push, hold, status wrap, ready younger reject behind old pending status | READY_FULL, SOURCE_HOLD, SERVICE, STATUS_ORDER, STATUS_COMPLETE |
| Abort | Error phases first/boundary/partial-tail/max × written/staged/partial × drain-before/with/after/no-last, contemporaneous write and follow-on reuse | ABORT_MARK, WRITE_CANCEL, CLEANUP_GRANT, CLEANUP_ACTION, CLEANUP_BOUND |
| Publish and retire | Consecutive final writes, old singleton pop plus publish, distinct append/TX/cleanup lookup, 5 returns in primary, pre-H threshold below/equal/above × four ECNs × credit changes | FINAL_RECORD, PUBLICATION, QUEUE_APPEND, LINK_APPEND, RETURN_CELL, future TX checks |
| Reset | Capture/full, partial, staged, publication, status, drain, cleanup, concurrent returns × new epoch reuse with changed bytes | RESET_STALE_ACTION, RESET_STATE, PRE_RUN_ACTION, WRITE_BYTES, future TX checks |

Required boundary cases are mandatory. Optional implementation choices
are mandatory in sealed component fixtures, reachable-only in production.
A write and its own final publication are separated by one edge. A same-edge
returned ID cannot be an old-free allocation. Small has two TX lanes and
one cleanup lane, so its physical return multiplicity cannot exceed three.
A structural case requires an actual sampled trigger for closure.
Directed, random-only and combined counts are separate. The matrix above
defines obligations. Proving and enumerating each feasible cross per
configuration remains a preparation gate.

| Registry | Profiles and latency | Required execution |
| --- | --- | --- |
| Directed tables, arithmetic/length sweep, detector pairs | Primary and small once for latency-independent component, both L=1/2 for storage-connected cases | Each mandatory boundary witness and legal neighbor, with first-edge alarm for each fault |
| mixed, scarcity, malformed, contention, reset_reuse | Same mapping | Preparation seeds 17,31,53,71,97,131,193,257; ≥4096 RUN-active edges per seed, plus cold seed-17 exact SV replay |
| Same workload registry on bound candidate | Same mapping | Those seeds plus 269,307,353,401,457,503,557,601,653,701,751,809; ≥8192 RUN-active edges |
| Long contention | Primary/small × composed L=1/2 | Candidate seed 907, 65536 RUN-active edges |
| PERF-01 four aligned sequences | Primary × L=1/2 | Mandatory, warmup 2048, scored 9216 edges and exact drain |
| Traffic permutations and small comparative rates | Both × L=1/2 | Supplemental rate reports, mandatory relevant functional retirement and accounting checks |
| PERF-02, held finals, beat-130 aborts | Per published workloads | Mandatory accounting from capture through drain, comparative rates reported separately |

Each workload uses staggered independent ingress stimulus with legal holds.
Scarcity targets old shortages and simultaneous returns. Malformed varies
the error phase and resynchronization. Contention shapes lane, queue and
arbitration overlaps. Reset reuse changes byte identities. All drivers
stop creating frames at cutoff, finish offered work, and drain only at run
end. A deliberate missing TLAST has an explicit legal recovery boundary
or reset cancellation. Keep named stimuli, simulator seed, clocks, epoch
cancellations and checked observation digests for replay.

## Production binding and proof obligations

Bind separate staged source lists for RX with legal caller, RX with real
pools, and RX plus one pooled Memory/TX path with matching store. Run
memory-connected stages at L=1/2 with the published geometries. Compare
physical commands and committed destinations independently. Preserve every
pool return lane. Replay returns at RX component level as caller events.
Composition must check returns from TX accept, including held output,
order, words, metadata, actual link lookup, binding and due RAM captures.
Audit retained TX and scheduler monitors only after freeze, under a newly
approved read scope, with provenance and legal and corrupt replay.

Plan separate SVA/SBY safety tasks for FP-ALLOC, FP-DESC, FP-CREDIT and
composed FP-TX. Run cover tasks for allocation at full occupancy, prefix
competition, all concurrent returns, abort after physical assignment,
reuse while descriptor stays live, both reset phases, and held TX final.
Keep sink and source progress assumptions out of safety. Use bounded
cleanup with arbitrary legal stalls, and separate fairness for eventual
drain. Report proof depth, induction result and cover depth separately.
Challenge each assertion with an isolated hook that changes the relevant
commit payload or enable. Reject build failures, timeouts, unreachable
triggers and unrelated first alarms as detector evidence.

For each negative pair, save the exact clean sample and change only the
named event or relevant field. Burst errors include missing, duplicate or
mixed-edge records. Other faults target cursor, prefix/rank, duplicate ID,
staging bypass, write data/link/mark/timing, phantom grant, double release,
status order, missing egress, stale reset and incomplete shutdown. Require
the first contractually detectable live alarm. The detector-removal
self-test must turn a known fault into an unmet qualification result.

A candidate run requires an exact bound revision and source identities.
Until the production adapter and sources are available, the candidate
route must return nonzero NOT_RUN. Preparation results are evidence about
the independent bench, fixture and detectors only.
