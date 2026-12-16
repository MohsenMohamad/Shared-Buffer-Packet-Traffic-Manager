# Ingress, admission and cleanup

This contract refines the [traffic manager](multi-egress-traffic-manager.md),
[interface records](multi-egress-interfaces.md), [payload store](payload-memory.md)
and [raw observations](verification.md#raw-edge-observations).
An edge consumes old state and sampled inputs. An update at `t` first
contributes old state at `t+1`. Local reset overrides every action.

## Connections

`N_RX/N_TX/N_Q` are 4/4/16 in primary and 2/2/8 in small. Use the profile
widths `R/T/Q/C/D/K` = 2/2/4/10/8/11 or 1/1/3/4/3/5 for ingress, egress,
queue, cell, descriptor and cell count. Descriptor counts use 9/4 bits.
All flags are one bit. Arrays are packed with lane zero least significant.
Fields below are listed high to low for packed records. An enable qualifies
its payload. Ignore absent payload, including unconsumed lookup data.
Zero is a real ID.

Use one `tm_memory_tx_pooled` instance in composition. It already contains
`tm_resource_pools`, queues, scheduler, TX and links. At an isolated RX
boundary supply equivalent pool, link, publication and control callers.
A pool-only composition connects the same pool signals directly, with a
legal TX return producer. Only the pooled composition drives the attached
Memory/TX system. Never account for the same action in two pools.

| Producer → consumer | Signals and width per lane | Coordinate and sampling |
| --- | --- | --- |
| Caller → RX → caller | `ingress` 124 in, `ingress_ready` 1 and `disposition` 52 out | Physical ingress, rising-edge capture and independent status pulse. Use the packet layouts verbatim. |
| Control → components | `clk`, local `rst_n`, desired `run_enable` to pooled, registered `running` and `initialized` back to RX | Scalars. Pool `ready` is `initialized`. The scheduler samples `run_enable && initialized`. |
| Control → RX | Global `dynamic`, per-qid `limit` K, `minimum` K, `alpha` 13, `ecn_enable` 1, `ecn_threshold` K | Independent unsigned policy values, stable before use. Validate full values before narrowing. |
| Control → pooled | `queue_config` 50 per qid, `port_config` 41 per egress | Quantum 13 or mode 2 and strict class 2, followed by bucket enable 1, rate 20 and capacity 16. |
| Pool → RX | `free_cells`, `unreserved`, `reserved_free` K each, `free_desc` 9/4, `held` K per qid | Old physical free F, U, reserved free F−U, available descriptors and H. Sample again after the merge. |
| Pool → admission | `rank_valid` 1, `rank_id` D | Up to N_RX dense old-free ranks, independent of commits. |
| Admission → pool → RX | `reserve_commit` 1, `reserve_cells` K, `reserve_qid` Q in, `grant_desc` D out | N_RX ordered commit positions. Capture projected ID in the selected physical ingress on this edge. |
| RX → pool → RX | `write_offer` 1 in, `write_accept` 1 and `write_id` C out | Scalar request and same-edge allocation. |
| RX → pooled | `committed_write` (enable, address C, data 512), `committed_append` (enable, predecessor C, successor C) | One write 523/517 and one possible append 21/9 on the acceptance edge. |
| RX → pooled scheduler | `publication` 71/52 | One compact queue record, accepted unconditionally on its publication edge. |
| Cleanup → pooled → cleanup | `cleanup_lookup` (enable, address C) in, `cleanup_next` C out | Independent abort lookup 11/5, same-edge result. |
| TX → links → TX | `tx_lookup` (enable, address C), `tx_next` C | Independent issue-edge lookup 11/5 inside the system. |
| Cleanup → pool | `cleanup_present`, `cleanup_has_cell`, `cleanup_done`, `cleanup_cell` C, `cleanup_qid` Q, `cleanup_desc` D, `cleanup_released` K | Single extra lane N_TX. Presence qualifies pre-release owner. Has-cell and done separately qualify physical and credit/descriptor returns. |
| TX → pool | `tx_present`, `tx_final`, `tx_cell` C, `tx_qid` Q, `tx_desc` D | Physical egress 0 through N_TX−1. Accepted cell-final returns one ID and credit, final also returns descriptor. Keep holes. |
| Pooled ↔ store | `ram_write` 523/517 and `ram_read` 11/5 out, `ram_data` 512 in | Untagged 1R1W. Independent enables, distinct addresses, fixed L=1 or 2, no ready. |
| Pooled ↔ sinks | `egress` 115/113 out, `egress_ready` in | Physical egress. TX feeds actual beat and frame-final acceptance back to scheduler. |

These are logical RX port names. Use existing production types and pooled
pins. No extra pool grant handshake, TX lookup port on RX, memory tag,
publication ready or new pooled functional pin is needed. Passive observation
inside composition **is** needed for actions hidden by the pooled boundary.

## Reset and control

Use active-low local reset, asynchronous assertion across at least two
rising edges and synchronous release after a rising edge (E2). Check
immediate suppression between edges of ready, disposition, packet valid
outputs, reservation, allocation, write, append, publication, read, prefetch
write, cleanup and returns. Invalidate capture boundaries, all work, owner
and status state, cursors and outstanding routes. Stale array contents
confer no ownership. Preserve RAM. Reassertion restarts initialization.

At E3, first sampling reset high, initialize pools and controls with RUN
clear. Counts are zero before initialization, then F=U=N_CELL, free
descriptors=N_DESC, H and reserved free zero. No E3 work. From E4 an
initialized idle caller may commit RUN. Use pre-edge
`rst_n && initialized && running` for activity, first possible at E5.
Never use the desired RUN level as combinational packet enable. No
additional latency after restart. Stream partners start at frame boundaries.

Until CSR integration, a synchronous caller owns validated configuration
and RUN. Use the traffic-manager reset defaults, including threshold 1,
and enforce all static, dynamic, ECN and scheduling ranges. Change policy
only stopped and idle. Hold desired RUN at the intended level between
commits. Enable or disable only at initialized global idle, including empty
captures, assemblies, staged cells, live contexts, drains, cleanup, status,
publication, queues, TX slots, reservations and pending reads. Supply no
new transfer on a disable edge under this caller contract. A source may
already hold the first beat before enable. In isolation the caller supplies
the same registered `initialized` and `running` views as composition.
Preserve admission, write and cleanup cursors through idle policy changes
and RUN transitions. The wrapper and AXI logic belong to later integration.

## Service and space

Capture means `ingress.valid && ingress_ready`. Service means an actual
pop of the oldest captured beat, including discard. Each is limited to
one per physical ingress per edge. A capture at `t` is invisible to
service until `t+1`, even into an empty FIFO. Retain both entries in order,
including full header metadata. Advance capture framing only on capture
and service framing only on service. Gaps do not consume bytes, advance a
frame or imply an error. Continue servicing queued beats during input gaps.
An unaccepted offer holds valid and the entire record through capture or
reset. It creates no repeated capture, decision or status.

**A · Readiness and service.** On an active edge assert ready
whenever occupancy is below two. At two, allow ready only for a guaranteed
old-head pop. Permit either full exchange or ready low on that pop. With
no pop at full, or inactive, ready is low. Derive ready entirely from
registered state, including any guaranteed service prediction. No path
from current stream inputs, sink ready, live bus commands or unregistered
external responses to stream/status outputs is permitted. Reset gating
is the sole exception. A full exchange consumes the old head, retains
the old second entry and puts the new beat last. Apply
`count' = count + capture − service`. Never overwrite an unserved head.

Service every structurally eligible old head on every active edge,
including when full exchange is declined. Both choices must meet the
[balanced rate](multi-egress-traffic-manager.md#traffic-workloads).
A blocked head remains immutable. There is no extra arbitration or retry
edge. Use these per-ingress rules in parallel.

| Old head or condition | Action |
| --- | --- |
| Empty, inactive or new header with old drain or cleanup pending | No service. A future frame may already occupy capture entries after an external TLAST. |
| Draining a rejected or aborted frame | Discard through the first serviced TLAST, even while cleanup is pending. No assembly or new status required. |
| Header without status room after this edge's pop | Hold. No decision, allocation or cursor contribution. |
| Otherwise available header | Apply the rotating prefix below and rule B. On grant validate this same beat. On reject discard, including a rejecting TLAST. |
| Admitted continuation with wrong keep or last | Service as discard, mark abort, never append offending bytes. An offending TLAST also ends drain. |
| Good payload for an existing partial cell | Service into that cell even at four occupied slots. |
| Good payload starting a cell | Require space under the staging rule below. |

**B · Staging eligibility.** Count completed unwritten cells plus
one for a nonempty partial assembly, maximum four per ingress. Opening a
cell consumes one slot. Filling or closing it consumes no additional slot.
A cell closed at `t` first competes at `t+1` if oldest. At four allow a new cell
only in exchange for an accepted old write on that ingress. Such exchange
is optional. Without exchange hold a beat that needs a new cell. Discards
need no slot, including drain, a header rejection or a grant with immediate
format abort.

For each otherwise eligible header evaluate the hypothetical result against
the current rotating prefix **before** testing staging space. Service a
reject even at full staging. A granted malformed first beat reserves and
marks abort on this same edge. Hold a fitting well-framed header if no slot
is available. It consumes no status slot, decision lane, rank or resources
and cannot advance the cursor. Continue the scan with the unchanged prefix.
Reevaluate a held header on each subsequent eligible scan. Only actual
decisions enter the batch. Never postpone a rejection to wait for credit.

A completed final beat frees the assembly role for the next edge even
while its staged data remains live.

Preserve independent receive information for each live frame. Associate
each staged cell with its descriptor, qid, position and final flag. Keep
header metadata, reservation, chain head/tail and disposition reference
for as long as needed. A new header can be serviced while an older final
is queued for write or pending publication. Do not serialize on a single
busy bit. Within an ingress write cells in service order across frames.
A format abort invalidates only that frame's partial assembly and unwritten
cells before the next arbitration. Preserve all older frames and statuses.

### Dispositions

Per ingress keep eight logical records. Pop exactly the pre-edge oldest
record if present and ready, emitting it on that edge without a sink
handshake. Never bypass an older unready record. Every serviced header
inserts one record if `old_count − pop < 8`. Save raw length, destination,
class and tag. Completion writes target the matching live record once,
independently of later descriptor reuse.

| Event at t | Record ready after t |
| --- | --- |
| Reject | New record with the header reason, even for malformed framing |
| Publication | Corresponding COMMITTED record |
| Cleanup completion | Corresponding FRAME_ERROR record, even if still draining |

A grant starts unready, including immediate abort. Earliest pulse for a
completion at `t` is `t+1`. Pop, insert and all distinct completions merge
on one edge. Advance logical head and tail independently modulo eight on
pop and insert. At full, read the popped generation before reusing its slot.
Initialize the new generation including any immediate reject. Preserve
other completions. Count changes by inserts minus pops only. Emit consecutive
ready heads on consecutive edges. Disposition codes are three bits, with
2 BAD_LENGTH, 3 QUEUE_LIMIT and 7 reserved.

## Ordered admission

Start the physical ingress scan at 0 on reset. Visit each port once cyclically.
Process up to N_RX serviced headers. Apply the [admission equations](multi-egress-traffic-manager.md#admission-and-conservation)
to old U, descriptor supply and H updated only by earlier grants. Validate
full-width route and length before indexing or narrowing. For legal headers
request `n=ceil(length/64)`. Use widened sums and products. Test permanent
impossibility with empty H, full U and free descriptors under the same
configured limits or minima and alpha. Preserve precedence BAD_ROUTE,
BAD_LENGTH, permanent QUEUE_LIMIT, NO_DESCRIPTOR, NO_CELLS, temporary
QUEUE_LIMIT. A failed header leaves the prefix unchanged. Continue the scan.
Neither TX nor cleanup returns enter the prefix.

| Index | Meaning on this edge |
| --- | --- |
| `i` | Physical ingress consuming its own serviced beat, disposition slot and any grant. |
| `j` | Dense zero-based position of that actual decision in rotated order. Skip blocked ports and continuations. Record `i` explicitly. |
| `reserve_commit[j]` | One only for a grant at decision j. Rejections leave holes. Unused trailing lanes are absent. Commit n and qid there. |
| `r` | Number of set commit bits strictly below j. For rank r below N_RX, `rank_valid[r]` means r is below old free descriptor count. Valid ranks are distinct arbitrary old-free IDs. |
| `grant_desc[j]` | On a commit require valid rank r and equality to `rank_id[r]`. Route that descriptor to i on this edge. Ignore uncommitted projections. |

Advance modulo N_RX past the physical ingress of decision zero even
if it rejects. Hold on an empty batch. For decisions on 3, 0, 2 with
reject, grant, grant use ranks 0 and 1 in lanes 1 and 2 for ports 0
and 2. The next start is 0. Admission results are two bits, 0 grant
and 1 reject, with 2 and 3 reserved. DROP
has no pending resource retry. Even an immediate abort consumes its full
grant in the prefix. Reject opens no descriptor.

## Write and publication

On each active edge grant the first old completed head in cyclic physical
ingress order, if any. Use a separate write cursor. Advance past the granted
ingress, hold without a grant. A partial or just-completed cell cannot win.
Pack 64 bytes in ascending byte lanes from serviced data. Ignore unused
tail bytes. Track cell position from zero.

A normal grant requires `write_offer`. The pool accepts on that edge when
initialized, offered and both old physical space and old reserved-free credit
exist. A legal staged cell already has that reservation, so acceptance is
required even at U=0. No same-edge grant or return supplies it. With no
acceptance there is no allocation, RAM write, chain advance or successful
staging pop. A missing required acceptance is an error.

If a later serviced beat marks the **granted frame** aborted on this edge,
the granted old prefix may commit or be canceled before the pool offer.
Advance past that grant either way. Cancellation suppresses offer and all
its effects and invalidates the unwritten prefix. Do not redirect an
already granted lane. A grant for an older or different frame proceeds
normally. An accepted allocation can never be canceled.

On acceptance use any physical old-free `write_id`. Assert the matching
`committed_write` and actual RAM write at that ID with the same word on
this edge. Capture the first address for a new chain without appending.
Otherwise assert `committed_append` and the actual link write from this
descriptor's old tail to the new ID. Update tail and assigned count once.
A committed abort-edge prefix follows these same rules and joins cleanup.
Never publish an aborted frame.

At good final write `w` register the completed frame for unconditional
publication at `w+1`. Consume the old publication while loading a new
final on that same edge. No scheduler grant or unrelated stall can defer
either operation. Supply present, qid, descriptor and compact metadata
(source ingress, tag, first cell, cell count n, length, original ECN,
mark request). Use **pre-edge H at w+1** including this frame, excluding
that edge's grants and returns. Request marking exactly when enabled,
H ≥ threshold and original ECN is 01 or 10. Preserve bytes and original
ECN. Check actual append at publication. Merge with old-head pops. The
new entry is first selectable at `w+2`, subject to FIFO order.

## Abort traversal

An abort at `m` fixes `k` to the assigned prefix length **after** any
coincident committed prefix write. Keep original reservation n and
descriptor. A pending context is per physical ingress. It first competes
at `m+1`, even without another capture or serviced TLAST. Drain may finish
before, with or after cleanup. A rejected frame needs only drain. If both
ends are required, first permit a new header on the edge after the later
end. Neither status readiness nor resource release waits for drain.

**C · Arbitration and cleanup.** Reset the independent write and cleanup
cursors to physical ingress 0. Each holds through no-grant gaps and idle
RUN changes and advances past its own granted ingress, modulo N_RX.
On every active edge with pre-edge cleanup work grant exactly one port,
the first pending ingress cyclically from the cleanup cursor. Advance
even for a zero-cell grant or a deferred completion. Without old work
there is no grant. New marks wait until the following edge. Selection
is independent of drain, TX returns, ready, publication and RAM service.

Each grant with assigned cells returns the current head exactly once.
For more than one remaining, enable the abort lookup on the reclaimed
address, consume the old successor that edge and retain it as the next
head. No lookup on a last or absent cell. Ignore stale link words.
TX independently samples its own old successor on a nonfinal read issue.
Both lookups and one append can coincide on distinct chains.

Completing on the last reclaim or the first grant for k=0 is always legal.
Defer only if the next grant for this owner is guaranteed to meet the
original deadlines **under all legal intervening contention**, including
new marks. An eventual timely grant on one favorable trace is insufficient.
Otherwise complete immediately. If deferred, keep the context pending,
retain its descriptor and full reservation and leave its status unready.
Finish on its very next grant without another physical return. Never defer
twice. Drain continues independently.

Observe the arbitration grant separately. Assert `cleanup_present` exactly
for a grant returning a cell or completing cleanup. Assert has-cell only
for a physical return and done only for completion. Completion alone
has no lookup or cell return. Never complete with assigned cells remaining.

Each physical return moves one assigned cell to reserved free, reusable
by an already-reserved owner next edge. Only done returns the descriptor
and releases **all n** credits once, including never-written and previously
reclaimed cells. Drive `cleanup_released=n` on done. On last reclaim plus
done apply both deltas. Do not release credit per reclaim. Apply all
physical and credit deltas together with other lanes.

In both profiles, absent reset, grant each pending abort within four edges
of marking and within four edges of each prior grant while still pending.
Complete by `m + 4*max(1,k)` inclusive, even with continuous TX returns,
a missing TLAST or stalled sinks. Deferral cannot extend either deadline.
Small has **no tighter contractual deadline**. An every-edge cyclic scan
can serve two contenders faster. Check its order separately from the
published bounds.

### Cleanup witnesses

These are required FMT-06 checks under the stated component preconditions.
Establish production reachability separately.

- **No margin.** In primary, mark four zero-cell aborts at m with cleanup
  priority zero. Grant ingresses 0, 1, 2, 3 at m+1, m+2, m+3, m+4
  respectively. Each must complete on its grant. Even the first deferred
  owner could return no earlier than m+5 because the other three must be
  served first. All four share deadline m+4. Observe four separate done
  actions, each releasing its own descriptor and full reservation once,
  with no lookup or physical return.
- **Sufficient margin.** In small, mark one zero-cell abort at m with no
  other pending work. Its first grant at m+1 can complete immediately or
  defer. At most one other ingress can intervene before its next grant,
  so completion is guaranteed by m+3, within m+4. If deferred, observe
  the grant at m+1 with no pool action. Require done at m+2 if uncontested
  or m+3 if the other ingress takes m+2. Only done releases the descriptor
  and all n credits and readies FRAME_ERROR for ordered emission. A missing
  TLAST cannot delay any of these grants or releases.

## Passive observation

Use independent clock and asynchronous reset sampling. Emit exactly one
complete raw sample per non-reset edge, including empty and initialization
edges. Preserve edge association through settling. Check immediate reset
gating before the next clock and sample synchronous release, initialization
and RUN separately. Also observe held external records and absence of
combinational feedthrough between edges. Check paths structurally where
sampling cannot establish independence.

| Phase | Required raw facts, in addition to the verification contract |
| --- | --- |
| Offered and old | Actual packet valid, ready, complete records, policy and RUN, capture heads and occupancy, stage validity including partial state, pending status and cleanup, all three physical cursors R, old owners, requests, arbitration grants, pool counts, ranks and both lookup inputs/results. |
| Serviced and decided | Actual FIFO push and pop independently, lane, serviced beat, first and discard flags, assembly write/close and invalidations. Dense decisions with ingress R, raw metadata 50, result 2, reason 3 on reject, route-valid and qid Q for a legal route, requested K for legal headers. Sample reserve lanes, counts, qids, projected IDs and destination context writes independently. |
| Committed destinations | Write winner R, descriptor D, position K, final flag, cancellation, offer, accept and ID, staged removal, committed word, actual RAM pins and link append. Sample final-record writes and consumption, publication and actual queue append separately. Record all status inserts, ready writes, pops and pulses with slot association. |
| Abort and return | Physical marks with descriptor, qid and n, assigned count and head when present. Scalar grant with ingress and owner, actual traversal, reclaim and completion, all physical return enables, IDs, owners and released counts at the pools. Keep TX and cleanup lanes distinct. |
| Settled | Re-sample counts, FIFO and stage occupancy, live contexts, chain state, status order and readiness, pending cleanup, publication slot, actual queue heads, activity and depths. In composition include scheduler ownership, RAM issues and due-slot writes, stream feedback and retirement per the verification contract. |

Use one presence bit per action. For logical observation use 2/3/4 bits
for capture/stage/status occupancies and 1/2/3 for respective slot indices.
Use actual enables, indices, records and ownership controls to normalize
other organizations. Preserve simultaneous writes and their destinations.
Do not synthesize a missing action from its request, a downstream symptom,
a DUT summary flag or a prediction. DUT cursors, counters, selected
routes and RAM data are observations only, never expected answers.
Derive mandatory actions independently from old modeled state and raw
handshakes. Check even when all action bits
are clear. Compare settled state after the whole batch. Accept permitted
alternatives only with all corresponding effects. Check arbitrary free IDs
for legality before using them for correlation. No assumed lowest-ID policy.

Only DV assigns a fresh 64-bit epoch on reset and a per-ingress 64-bit
sequence at first capture, joining service in FIFO order. Use descriptor
lifetime for live correlation and retain status identity beyond release.
Tags may repeat. No production epoch, sequence or enriched memory payload.
