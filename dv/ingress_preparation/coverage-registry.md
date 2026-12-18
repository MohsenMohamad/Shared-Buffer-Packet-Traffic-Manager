# TM18 component coverage denominator

The original freeze, both refinements and the approved storage scope revision
govern this registry. The component geometry is primary (4 RX/4 TX, 1,024 cells,
256 descriptors) or small (2 RX/2 TX, 16 cells, 8 descriptors). Storage L=1/L=2
keeps its separate directed denominator. A component TX return is a legal
caller event, not a substitute for a composed egress transfer or read issue.

The SV registry enumerates identities before reading a trace. Each identity
can have D (directed), R (independent random), and C (D or R) obligations.
An R hit may also be a D hit. R minus D is reported separately. Only complete,
checked positive traces contribute. Replays, failed traces and detector
negatives cannot add hits. Existing subset identities remain required.
JSON Lines records carry the profile, family, identity and required category.
A missing row remains a failing requirement until witnessed or excluded by
a documented contract argument. Counts never define the required keys.

## Cross definitions

Enumeration in the SV registry fixes the exact product and category switches.
The tables describe the semantic axes. A boundary cross distinguished below
is not an assertion that unrelated values on that edge are interchangeable.
One observation may satisfy more than one named relationship.

| Family / identity | Checked sampling event and axes | Categories |
| --- | --- | --- |
| ADM-PREFIX / reason | Actual serviced header × dense decision position × earlier successful rank × outcome (grant, BAD_ROUTE, BAD_LENGTH, permanent limit, no descriptor, no cells, temporary limit) × same-edge physical-cell and descriptor-return mask. Count prior successful grants independently of prior rejects. | C for each feasible tuple. D on isolated outcomes and the last/first available-resource neighbors. R for grants and both resource shortages, including later ranks and coincident returns. |
| ADM-PREFIX / cursor, queue | Per active batch sample old cursor, actual cyclic port offset, dense position and first outcome; sample empty scans without a decision. For valid routed decisions compare qid with earlier valid decisions (none, same only, different only, both), then cross the outcome. | C for cursor/position and queue relationships. D for empty scans, physical wrap, first rejection/hole and same/different qid. R for independent contention. |
| ADM-PREFIX / supply, static | Grant/reject using pre- and prefix-supply states. Supply classes are zero/one/many descriptors and zero/short/exact/above demand for unreserved credits. Compare each independently against actual same-edge returns. For static legal headers cross below/equal/above L, empty-policy permanence, and grant/shortage/temporary outcome. | D for last descriptor or credit, old versus prefix shortages, return non-bypass and static boundary neighbors. C for declared supply and limit relationships. |
| DYN-SHARED / shape, rounding, prefix | On legal dynamic decisions derive protection shape from prefix H and H+n (protected interior, exact minimum, crossing, starts at minimum, already above). Cross minimum sum (zero, partial, full), post-reservation S (negative, zero, positive), and the comparison of new E to floor(A×S/256). Positive S separately crosses A codes 0, 1, 64, 255, 256, 257, 4096 and other, exact or fractional product, and comparison. Cross a prior successful prefix grant to the same or different queue. | C across shape, minimum sum, shared-room and rounding products selected in SV. D at protection/zero-room/rounding boundaries. R for real protected crossing with shared comparison and independently sampled alpha boundaries. |
| CAP-STAGE-STATUS / capture | Old depths 0/1/2 × offered valid × required pop × ready. A capture is valid and ready. Full exchange and decline count only on an offered valid with an actual old pop. A held full offer must survive until capture or reset. | C for the legal truth table, D for both full choices and old-pop/new-push, R for independent live full exchange. |
| CAP-STAGE-STATUS / stage | Old occupied slots × local accepted old write × service into partial, opening a slot, closing a cell, discard, or held new-cell head. Cover registered close then first write. At literal depth four use sealed structural fixtures for full exchange, decline, partial progress, and bypass-free discards. Preserve branch-specific ownership through checking. | C for live legal boundary combinations and D for the structural alternatives, kept distinct from naturally reachable occupancy. |
| CAP-STAGE-STATUS / status | Old depth × old head ready/pop × insert × no/one/two old completions, with each completion and slot identity checked. Include head and tail modulo-eight wrap independently, full exchange, ready younger record behind an unready older record, and concurrent publication/cleanup completion. | C for live storage occupancy, inserts, pops and distinct completion relationships. D for wrap/ready exclusion and structural full choices. R for live turnover and completion with overlapping arrival. |
| FMT-LIFETIME / mark, materialization | From monitored service classify consumed offset (first, interior, cell boundary, final-full, final-partial) and malformed keep/early-last/missing-last, including simultaneous errors. Mark cross uses old written prefix, completed unwritten prefix, partial occupancy and accepted/canceled/suppressed old same-frame write. A committed abort-edge write is included in k. Maximum declared length is a distinct boundary. | C for declared offset, materialization and write combinations. D for each framing phase and both optional outcomes, R for independently varied malformed frames with materialized data. |
| FMT-LIFETIME / cleanup, drain | Join the mark to checked reclaim(s), optional defer/next grant, completion and service of the terminating TLAST. Cross k=0/1/multiple and relevant phase/choice with drain before, at or after cleanup, or absent until reset. Check prefix cleanup order, preservation of other owners, and actual subsequent reuse. | C for identified live joins and D for each completion/deferral, order, cancellation and reuse alternative. R for independent drain/reclaim overlap. |
| WRITE-PUBLISH-RETURN / overlap | Cross actual write, actual publication and number of physical cell returns, split normal return and cleanup. Separately sample accepted first versus appended writes, a final write consuming an older publication, the next-edge publication identity, a different old singleton pop on the publication edge, and simultaneous link append with independent TX and abort lookups. | C for write/publication/return multiplicity, D for each boundary, including five distinct primary returns, and R for independent overlap. |
| ECN-CREDIT / pre-H | On publication cross four original codepoints, enable, old H below/equal/above threshold, same-qid accepted grants, TX cell retirement, and cleanup kind (none, physical-only, completed credit release). Compare mark against old H. Separately cross actual positive/negative/no net H delta across the threshold relation. | C for the cross product. D for LSB codepoints and equality with both increase and decrease. R for independent same-queue credit changes at publication. |
| RESET-PHASE / reuse | Join asynchronous assertion and the prior checked old/settled capture, full capture, partial, completed stage, publication, ordered status, drain, pending cleanup and actual return activity to later reuse. Descriptor, physical address and tag all match one canceled old live cell. At least one common valid input-derived byte changes. For an interrupted capture without its own address, another live owner supplies the reuse identity. | C for each listed phase and combined live phase edges. D for the required phase and actual restart reuse, R for independently chosen dirty resets with reuse. |

## Exclusions and structural fixtures

- A decision is dense. Its earlier grant rank is at most its position.
  Its cyclic port offset is at least its position. No invalid route has
  an applicable qid/demand comparison. A bad length has no applicable
  demand. A descriptor-only return requires cleanup because a normal
  frame-final return also contains a physical cell. The cleanup owner
  has pre-edge pending state and cannot service a header on that edge.
  Therefore a descriptor-only return is impossible on a full decision batch.
- For every prefix, U decreases only by prior reservations and D decreases
  by the earlier successful rank. A later decision cannot gain room from
  an earlier reject or any return. A positive headroom transition is not
  a bin. The policy empty-state check runs before D/U shortages.
- Let B be sum(M), and E the sum of positive H−M. The shared remainder
  before borrowing is C−B−E. At B=C there is no live excess, and a new
  borrow necessarily has a negative post-remainder. At B=0 a request
  with enough U cannot make post-remainder negative. A protected-only
  request has no alpha threshold/remainder. For positive S, Enew+S
  is at most capacity, and Enew>0. The rounding registry checks this
  arithmetic domain before requiring a comparison. A multiple of 256
  has no fractional product, and 255 or 257 has no integral positive
  product below S=256. Small cannot have a positive-S shared grant at
  alpha 1, or reach a 16-bit product overflow (A×S≤4096×15).
- At depth zero there is no old capture pop. Below two ready is required.
  At full, ready implies a pop. Offered payload can affect capture but
  cannot affect old-head service or make the current beat visible.
- A live staging queue has at most two completed words. Two sufficiently
  close completions may be a full word followed by a tail, but among any
  two consecutive completion gaps the sum is at least nine service edge
  intervals. After a partial tail the next first complete word needs eight
  service beats, since the minimum legal length is 60 bytes. Abort only
  invalidates storage. From the start of a continuously nonempty busy
  interval, an old completed head is removed in at most P active edges
  (P=4/2), and further heads are removed at intervals at most P. A canceled
  write invalidates the granted prefix. For m arrivals since busy start
  the earliest last arrival is at least 9×floor((m−1)/2)+(m−1)%2 edge
  intervals after the first, so backlog is at most two after arrivals.
  A partial consumes one more slot. Capture and gaps only slow arrivals.
  Thus literal four-slot alternatives are structural precondition checks,
  separate from composed live occupancy, and are still required.
  On small, two overlapping completions must be consecutive (a full
  word and the tail). The older word is already eligible on the tail
  edge t and is accepted no later than t+1. The next partial cannot
  open before t+1, so two completed and a partial cannot coexist at
  a sampled edge. Small's live staging bound is two.
- A good completed frame's final word has at most one earlier completed
  word ahead at its close at t. That older word was eligible by t and
  leaves no later than t+P−1. The final writes by t+2P−1, publishes by
  t+2P and makes its status ready for the next edge. No younger header
  services before t+1. A blocked old status head can therefore coexist
  with at most 2P younger records. An unready aborted owner blocks
  younger headers until completion/drain, while a reject is ready
  immediately. A pop edge cannot grow the ring. This bounds naturally
  reachable status occupancy by min(8, 1+2P), which is 5 on small and
  8 on primary. A full old status without a pop cannot insert. A
  same-edge completion cannot bypass the old ready check, nor target
  a freshly inserted generation. Qualify small's logical capacity
  behavior structurally even when the natural bound is tighter.
- A cleanup completion has pre-edge pending cleanup, so a new header
  cannot insert on that ingress. A publication cannot coexist with a
  same-ingress status pop. To see this, let its frame start at s.
  Every preceding owner's ready edge is at most its own final-service
  edge plus 2P, or is earlier than the next header for a reject/abort.
  Since each later header needs at least one edge, the ordered-pop
  recurrence bounds the last preceding pop by s+2P. The earliest
  publication is s+9 (eight service beats, final write, publication),
  and 2P is at most eight. The publication's own record is still
  unready. Hence neither pop nor insert accompanies two completions
  on one ingress, and one completion cannot accompany both.
- A first-beat abort has no prior prefix or partial. Nonfinal good
  service advances the offset by eight bytes. Full words of an individual
  admitted frame close at least eight edges apart, exceeding the writer
  interval. Only the most recent full word can still be unwritten at mark.
  An offending TLAST completes drain at mark, before any cleanup grant.
  Missing TLAST at reset and late drain are separate classes. Universal
  safety of optional cleanup deferral remains the approved TM20 proof.
- A publication cannot write its own final word, pop its own new queue
  entry, or retire its own cells on that edge. It can coincide with
  actions on other owners. There are at most P+1 physical return lanes.
  Cleanup can have a physical return, credit release, or both. Only an
  accepted TX cell-final and completed cleanup decrease H. A reclaim
  without cleanup completion makes no credit delta.
- On small, a physical reclaim cannot coincide with both a publication
  and a write. A physically assigned abort must first service eight
  good beats. All older final words on that ingress leave at most
  three edges after their close, before the abort is marked. Its own
  staged words invalidate at mark, and it cannot serve a later header
  while cleanup is pending. Thus neither the previous-edge final write
  nor the current write can come from the cleanup ingress. On the
  remaining ingress a new frame needs at least eight service beats to
  close its first word after the preceding frame's final close, while
  the preceding final word leaves within three. That ingress cannot
  produce consecutive writes starting with the preceding final. This
  excludes the simultaneous triple from live small coverage.
- An asserted reset cannot perform a physical return, write, or status
  emission. A return-qualified reset uses the last checked active edge
  before assertion. Pre-edge publication/cleanup state and stale activity
  after assertion are distinct. A reuse claim requires actual accepted
  old/new RAM observations and checked changed bytes.

## Stable keys and supplemental execution

The key after each family is the sample name followed by slash-separated
indices in declaration order. Admission outcome indices are grant, bad
route, bad length, permanent limit, descriptor shortage, cell shortage,
and temporary limit. A return mask uses bit 0 for a physical cell and bit
1 for a descriptor. Dynamic comparison indices are less, equal and
greater. Protection shape and reset phase indices follow their named SV
enumerations. Framing errors use bit 0 for keep, bit 1 for unexpected
TLAST and bit 2 for missing TLAST. The drain-order indices are before,
same edge, after, and interrupted by reset.

Structural staging indices 0 through 6 identify local exchange, optional
decline, partial-cell progress, rejected header, malformed granted header,
drain discard, and hold with a remote writer. Each starts with checked
slot content, status identity and reservation. Each positive includes
its own reset cancellation check. A failure is reproduced on the target
edge by altering the sampled action, with the seed and trace retained.
The status indices distinguish full exchange with both pointers at slot
seven and full hold behind an unready slot-seven owner.

The supplemental `closure_hazards` workload runs the original eight
seeds for each profile with at least 4,096 checked active edges and a
cold seed-17 replay. Its independent randomization concentrates traffic
on common queues, samples all codepoints and both enable choices, varies
short, cell-boundary and maximum lengths, and injects early or missing
TLAST with independent keep corruption. It adds to the five existing
workloads, whose seed lists and stimuli are preserved.

The [coverage audit](coverage-audit.md) preserves the original identity
set and records each sampling correction or reachability exclusion with
its contract argument and legal neighbors. The [coverage ledger](coverage-checkpoint.jsonl)
records the profile and category counts from the focused replay. The final
registered campaign passed the same denominators with zero misses.
[Execution record](execution.md)
