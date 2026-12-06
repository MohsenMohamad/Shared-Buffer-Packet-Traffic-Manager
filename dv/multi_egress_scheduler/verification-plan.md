# Scheduler preparation plan

The published scheduling, queue, observation and local-reset boundaries define
the expected behavior. The caller supplies one already-owned legal publication
per edge, with one pre-edge-free descriptor and unique assigned cells, and
retains ownership across queued and bound phases. Retired addresses are
available to the caller on the following edge. Tags may repeat. Ingress,
admission, dispositions, allocation, AXI transactions, and payload memory
are outside this boundary. The TX caller supplies stable abstract beat offers
on the active owner and independent sink ready; accepted finals release the
descriptor. Early cell return can be omitted conservatively by reserving
all cells until frame-final. The control caller supplies at least two sampled
local-reset edges, initialization, legal idle policy commits and RUN commits.
Payload readiness is abstracted at this boundary, omitting the read-latency axis.

## Risks, checks and mandatory bins

Each applicable row is required separately on primary and small. Coverage is
sampled only after successful whole-edge comparison. Profile-specific lanes,
frame-size limits and owner counts bound the feasible tuples.

| Requirements / risk | Live checks | Mandatory targets |
| --- | --- | --- |
| SCH-01, SCH-06 wrong RR cursor, hole or lane | Rotate from expected cursor over token-eligible old heads, compare exact qid/ID and next cursor | Every eligible mask 0–15 x cursor 0–3 on each physical egress, including wrap, and checked RR binds |
| Q-01–04, IF-04, IF-06 stale or bypassed head | Actual append, old pop, complete binding and slot-write payload, merged heads/depths, active and owner counts | Old depth 0 with append/absent bind; depth 1 and >1 with either same-q append relation on a pop; same singleton replacement plus final pop alone and different-q append |
| SCH-02 byte or visit error | Predict miss/add/subtract, cursor and visit states (including parked) and 13-bit transient bound | NEW_MISS, NEW_BIND, KEEP_BIND, KEEP_MISS, RESUME_BIND, RESUME_MISS; NEW_BIND depth 1 with/without same-q append; KEEP_BIND depth >1 and retained singleton replacement; 64/65, min/max quanta and maximum length |
| SCH-03 priority starvation or state changes | Strict eligibility from old heads, entire lower-state equality on strict service | All strict indices win over an eligible lower group; ineligible strict with eligible lower; measured strict-only and capped windows |
| SCH-03, SCH-05 successor steals or early binding | Old slot availability, actual captures, accepted finals, promotion and post-edge active record | Remainder 17/16/15 with one occupied slot; full at 16/15; one-before/same/after priority arrivals with active + expected slot transition; bound successor through stalled EOF and following-edge offer |
| SCH-04 fixed-point or ordering error | Queue and port side pre-edge tests and current balance after debit/refill/saturation; bound and delivered bytes counted separately | Disabled, queue-only, port-only, dual; each independent limiting side and both; <, =, > threshold for enabled limits; 0.25/0.5, one LSB, min/max rate and capacity, saturation carry, refill through stalls/full slots |
| SCH-06 serial bottleneck or stolen slot | Full physical lane mask including holes; independent slot/use per egress | Every bind count 0..N_TX; lane holes; 0..N_TX-1 peers bind cross every physically stalled full lane |
| RST-01/02, CSR-03 stale epoch or illegal lifecycle | Immediate absence, clear state and owner map, initialized idle, RUN edge full balances, clean restart | Reset with parked visit, threshold balance, candidate, and two slots; idle RUN off, legal reconfiguration, reused tags/IDs and checked first selection |
| SCH-01–06 missing last edge or nondeterminism | Compare every event presence and payload on each lane and require no outstanding owners at shutdown | Eight named 2,048-edge RUN-active seeds/profile with full drain, seed 17 replay compared exactly in SV |

The mode/event/profile bins require idle, append, bind, acceptance, promotion
and stall/full for RR, DRR and strict-plus-DRR. Credit outcome bins apply only
to lower-group DRR visits. Strict-arrival offset is relative to the **first**
successor opportunity; late arrival can coexist with two occupied slots. The
small profile does not have primary descriptor/cardinality high bits. Exercise
its own high descriptor bit and valid cell counts. An eligible empty head,
a successor without an active frame, and two binds to one port are infeasible.

## Directed witnesses

1. RR mask/cursor sweep. Move a lane cursor with a legal single-class bind,
   then keep the lane full while gathering exactly the target classes.
   Retire the active owner with both slots occupied, then compare the first
   opportunity against the first set bit in rotated mask order. A publication
   to empty binds no earlier than the following edge. At same-q singleton
   replacement compare both complete old and new records, including duplicate
   tags and different high descriptor/metadata bits. Contrast different-q
   append and unaccompanied pop.
2. Byte DRR. Quantum 64, queue [65, 64]. First visit adds 64 and misses;
   second adds 64, binds 65, and retains 63; the 64-byte successor misses
   with 63 and no new quantum. In a reset neighbor use [64, 65], leaving
   exactly zero after the first bind. A singleton with a same-q publication
   retains the visit; without replacement the cursor advances and credit is
   zero. Republish that class on the empty edge and open a new visit on the
   following eligible opportunity. For the exact transient upper bound use
   Q=4096, debit lengths summing to 4096-(MAX_FRAME_BYTES-1) without making
   the queue empty, miss on a maximum frame, then revisit. For primary use
   1280+1281, for small use twenty 192s plus 65. At a measured sustained
   window compare bytes = added quantum + initial deficit - final deficit
   per class, and count undelivered bytes in the active and next slots.
3. Park. Use Q=4096 with a minimum-capacity bucket. Deplete enough credit after
   a bind that the next head is blocked; park through a fitting peer. Delay
   the next opportunity and refill to exact threshold, then resume with saved
   deficit. For a failing resume use Q=MAX_FRAME_BYTES+4, a maximum-frame
   debit leaving four bytes, and a token-blocked maximum head. Park two visits on the same
   egress before making them eligible together in cursor order. A skipped never-visited head has zero
   deficit. In strict mode save the entire lower state across strict service.
4. Priority/binding. For each strict index choose a 136-byte active (17 beats),
   a lower head and a distinct strict publication. Accept beat 1 with no
   successor capture (old remainder 17). Publish strict at offset -1, 0 or +1
   relative to the next binding edge. Compare the selected old head at 16 and
   the immutable bound record at 15; separately delay binding to 15.
   Stall active EOF, retire it, compare promotion and accept at earliest on
   the following edge. Under continuous eligible strict load count zero
   lower binds; with an enabled strict cap require actual lower binds.
5. Tokens. Small profile C=192. Bind 64 on edge 0, accept on 1–7 and 10,
   stall 8–9, bind 66 on 10 while accepting the active final, publish 65 on
   10. Old balance at 11 is 64.75 (rate .25), preventing binding; at 12 it
   is 65 and permits binding. Retroactively applying refill to eligibility
   violates the old-head check. Rate .5 and a 69-byte second bind yield
   64.5 at 11 and 65 at 12. For a one-LSB case accrue from
   64 at rate 257/65,536 for 255 increments to reach 65 minus one LSB. Arrange
   an otherwise open opportunity on that edge. Use 64.75 + .5 = 65.25 as
   a standalone arithmetic check; that pre-balance is unreachable at a
   constant .5 from integer initialization. Compare queue-only, port-only
   and dual cases, idle max-capacity carry and stalls with no new debit.
6. Parallel and reset. Publish one per edge while other slots stay closed,
   then align their next opportunities with old heads. Check actual 0..N
   binding lanes in the same transaction. Hold a full port and advance only
   peers. Reset each state listed in the matrix, hold two edges, initialize,
   reconfigure and enable RUN while idle. Reuse IDs/tags on the first
   post-reset publication. Confirm enabled balances are full on RUN commit.

## Detector qualification

Isolate each fault on a triggering edge with a passing unmodified neighbor at
the same trigger. Require the named alarm and the trigger in SV. Expected
alarms cover wrong eligible RR class/wrap, byte-versus-beat credit, double
quantum on resume, erroneous replacement clear, post-refill bind, missing,
late and duplicate debit, saturation carry loss, early binding at 17,
tentative debit, successor replacement, cross-egress corruption, missing
last binding and stale reset state. Nonempty shutdown is a separate detector.
Missing triggers, unrelated alarms, crashes and timeouts fail preparation.

## Contract rulings

Physical slot address on simultaneous active-final and successor capture needs
an adapter or ruling if the two names are physical rather than logical. The
check compares the actual capture payload, final owner, promotion and settled
active/next records. A fixture's logical role is not an internal RAM address.
The contract does not expose disabled balance storage or encode a pending
metadata choice; neither is interpreted as a transfer. Expose actual commit
signals and semantic settled state via an adapter without recomputing the
selection. A RUN restart after idle policy reconfiguration with a nonzero
old cursor needs a ruling if a mode change is intended to reinitialize that
cursor. Exercise idle reconfiguration from reset cursor zero until clarified.
