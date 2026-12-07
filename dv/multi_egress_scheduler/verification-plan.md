# Scheduler preparation plan

The published scheduling, queue, observation and local-reset boundaries define
the expected behavior. The caller supplies one already-owned legal publication
per edge, with one pre-edge-free descriptor and unique assigned cells, and
retains ownership across queued and bound phases. Retired addresses are
available to the caller on the following edge. Tags may repeat. Ingress,
admission, dispositions, allocation, AXI transactions, and payload memory
are outside this boundary. The TX caller supplies stable abstract beat offers
on the active owner and independent sink ready. Accepted finals release the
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
| Q-01–04, IF-04, IF-06 stale or bypassed head | Actual append, old pop, complete binding and slot-write payload, merged heads/depths, active and owner counts | Old depth 0 with append and no bind. Pop at depth 1 and >1 with either same-q append relation. Cover singleton replacement, final pop alone and different-q append. |
| SCH-02 byte or visit error | Predict miss/add/subtract, cursor and visit states (including parked) and 13-bit transient bound | All six new, retained and resumed visit results. NEW_BIND at depth 1 with either same-q append relation. KEEP_BIND at depth >1 and with singleton replacement. Include 64/65-byte heads, min/max quanta and maximum length. |
| SCH-03 priority starvation or state changes | Strict eligibility from old heads, entire lower-state equality on strict service | All strict indices win over an eligible lower group. An ineligible strict head permits eligible lower service. Measure strict-only and capped windows. |
| SCH-03, SCH-05 successor steals or early binding | Old slot availability, actual captures, accepted finals, promotion and post-edge active record | Remainder 17/16/15 with one occupied slot and 16/15 with two. Include priority arrivals one edge before, on and after the binding edge, stalled EOF and the next-edge offer after promotion. |
| SCH-04 fixed-point or ordering error | Queue and port pre-edge tests and balances after debit, refill and saturation. Count bound and delivered bytes separately. | Each enabled combination and limiting side, with below, equal and above threshold. Include 0.25/0.5, one LSB, min/max rate and capacity, saturation carry, and refill through stalls and full slots. |
| SCH-01, SCH-02, SCH-03, CSR-03 cursor loss on idle policy or RUN changes | Seed nonzero cursors independently. Check the entire cursor vector at STOP, each CONFIGURE and START, then hand-check arbitration. | Every physical lane in all six directed mode changes and all three unchanged-mode restarts. Strict precedence preserves the cursor and lower arbitration resumes from it. |
| SCH-05, IF-06 final and same-edge binding | Verify old final, single actual destination write with complete record, logical promotion, empty next slot and earliest subsequent accept. | Both fixture placement styles and a checked same-edge retire/bind followed immediately by a new-owner beat on every lane. |
| SCH-06 serial bottleneck or stolen slot | Full physical lane mask including holes and independent slot use per egress. | Every bind count 0..N_TX and lane holes. Cross 0..N_TX-1 peer binds with every physically stalled full lane. |
| RST-01/02, CSR-03 stale epoch or illegal lifecycle | Immediate absence, clear state and owner map, initialized idle, RUN edge full balances, clean restart | Reset with a parked visit, threshold balance, candidate, and two occupied slots. Exercise idle RUN off, legal reconfiguration, reused tags and IDs, and first selection. |
| SCH-01–06 missing last edge or nondeterminism | Compare every event presence and payload on each lane and require no outstanding owners at shutdown | Eight named 2,048-edge RUN-active seeds/profile with full drain, seed 17 replay compared exactly in SV |

The mode/event/profile bins require idle, append, bind, acceptance, promotion
and stall/full for RR, DRR and strict-plus-DRR. Credit outcome bins apply only
to lower-group DRR visits. Strict-arrival offset is relative to the **first**
successor opportunity. Late arrival can coexist with two occupied slots. The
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
2. Byte DRR. Quantum 64, queue [65, 64]. The first visit adds 64 and misses.
   The second adds 64, binds 65 and retains 63. The 64-byte successor misses
   with 63 and no new quantum. In a reset neighbor use [64, 65], leaving
   exactly zero after the first bind. A singleton with a same-q publication
   retains the visit. On a true-empty pop, the cursor advances and credit is
   zero. Republish that class on the empty edge and open a new visit on the
   following eligible opportunity. For the exact transient upper bound use
   Q=4096, debit lengths summing to 4096-(MAX_FRAME_BYTES-1) without making
   the queue empty, miss on a maximum frame, then revisit. For primary use
   1280+1281, for small use twenty 192s plus 65. At a measured sustained
   window compare bytes = added quantum + initial deficit - final deficit
   per class, and count undelivered bytes in the active and next slots.
3. Park. Use Q=4096 with a minimum-capacity bucket. Deplete enough credit after
   a bind that the next head is blocked, then park through a fitting peer. Delay
   the next opportunity and refill to exact threshold, then resume with saved
   deficit. For a failing resume use Q=MAX_FRAME_BYTES+4, a maximum-frame
   debit leaving four bytes, and a token-blocked maximum head. Park two visits on the same
   egress before making them eligible together in cursor order. A skipped never-visited head has zero
   deficit. In strict mode save the entire lower state across strict service.
4. Priority/binding. For each strict index choose a 136-byte active (17 beats),
   a lower head and a distinct strict publication. Accept beat 1 with no
   successor capture (old remainder 17). Publish strict at offset -1, 0 or +1
   relative to the next binding edge. Compare the selected old head at 16 and
   the immutable bound record at 15. Exercise a binding delayed to 15 as well.
   Stall active EOF, retire it, compare promotion and accept at earliest on
   the following edge. Under continuous eligible strict load count zero
   lower binds. Require actual lower binds in the strict-cap case.
5. Tokens. Small profile C=192. Bind 64 on edge 0, accept on 1–7 and 10,
   stall 8–9, bind 66 on 10 while accepting the active final, publish 65 on
   10. Old balance at 11 is 64.75 (rate .25), preventing binding. The
   balance at 12 is 65 and permits binding. Retroactively applying refill to eligibility
   violates the old-head check. Rate .5 and a 69-byte second bind yield
   64.5 at 11 and 65 at 12. For a one-LSB case accrue from
   64 at rate 257/65,536 for 255 increments to reach 65 minus one LSB. Arrange
   an otherwise open opportunity on that edge. Use 64.75 + .5 = 65.25 as
   a standalone arithmetic check. A constant .5 rate from integer
   initialization reaches only integer or half-byte fractions. Compare queue-only, port-only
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
last binding, stale reset state, an erroneous cursor clear on idle mode change,
and a duplicate physical frame-slot write on coincident final and binding.
Nonempty shutdown is a separate detector.
Missing triggers, unrelated alarms, crashes and timeouts fail preparation.

## Approved expectation extension

The extension revision records the approved cursor and slot semantics in the
specification. The original freeze and independent model remain the reference.

1. Seed each egress with a single legal lower-class dispatch and drain. Check
   the independently computed nonzero cursor vector after STOP, after each
   per-egress mode write, and after START. Cross all old and new modes,
   including a RUN-only restart for each unchanged mode. Hold a long active
   frame to stage competitors. Check rotation through the saved cursor and
   strict priority followed by lower arbitration from that cursor.
2. Publish a distinct successor record one edge before the only active
   frame's final acceptance. On the next edge require the old final, the
   complete successor record in exactly one observed physical destination,
   and the settled logical active role with the next slot empty. Check the
   old owner is released and the successor accepts the following beat.
   Observe both destination lanes and the actual bank ownership controls.
   The fixture exercises direct replacement and physical-slot rotation.
