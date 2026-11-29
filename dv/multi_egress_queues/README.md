# Queue verification preparation

The live UVM scoreboard checks FIFO publication order, atomic queue update,
head metadata and the active bitmap for 4×4 with 16 queues and 256 descriptors
and 2×2 with eight queues and eight descriptors. The caller model tracks
reservation credits and the physical descriptor owner from admission through
RX, queue and TX or abort. Dispatch moves the old head to TX. Each accepted
final beat of a cell releases one credit and the accepted final frame beat
releases the descriptor. Abort cleanup releases the remaining reservation
and descriptor at completion. Eligibility for new grants uses pre-edge
ownership and credit.

The passive monitor samples publication, selection and queue views before each edge and
the observation batch and merged views after the edge settles. The FIFO
model takes the monitored publication input as its append record and the
scoreboard checks that the ABI reports the same publication. It checks
full dispatch owner and length, and depth, validity, owner, head cell, cell
count, length, original ECN and captured mark request on the head view. The
synthetic adapter uses a ring. The stimulus ledger uses descriptor phase and
publication rank. The scoreboard FIFO uses ordered lists and has no access
to either producer.

The boundary starts with already validated publications and committed
physical-egress selections. The fixture emulates accepted cell-last and
frame-last transfers for ownership accounting. Final-write timing, ECN
policy, scheduler policy, actual cell allocation and data, TX serialization
and accepted port handshakes belong to integration checks.

## Frozen acceptance matrix

| Risk | Legal witness and expected observation | Named checker qualification | Requirements |
| --- | --- | --- | --- |
| Empty bypass | Publish A with a same-qid selection attempt. Dispatch is absent and A is the next head. | `BYPASS` on a fabricated dispatch of A. | Q-01, Q-02 |
| Singleton loss | Replace A with B while dispatching A with its old length and metadata. Depth remains one and B is the only entry. A pop without replacement empties the queue. | `LOST_EXCHANGE` on a dropped replacement. | Q-02, Q-03, Q-04 |
| Stale successor or wrong tail | Append D while dispatching A from A, B, C. Head becomes B immediately and drain yields B, C, D. | `WRONG_SUCCESSOR` on the stale old head. | Q-02, Q-03 |
| Lost or misplaced physical lane | All lanes, sparse masks and the highest lane alone with same-qid exchange and unrelated qids. Every class enters and drains. All untouched queues retain their views. | `DROPPED_HIGH_LANE` on absence at the highest lane. | Q-02, Q-03, Q-04 |
| Pooled resource alias or early return | Queue all IDs, dispatch without freeing one, then retire and reuse. With one separately RX-owned ID, exchange at queue depth `N_DESC-1` while retaining total allocation. Include partial retirement and cleanup with unrelated reservation. | `LIFETIME` on a descriptor return at dispatch. Pre-state grant and full-identity checks reject early reuse and aliasing. | ADM-02, MEM-02, MEM-06 |
| Stale state across reset | Reset live queues for ID zero, a middle ID and the highest ID. Republish with the same tag and ID and new epoch, length and ECN/mark. Ignore poisoned absent records and invalid head payloads. | `STALE_METADATA` when old ECN/mark reappear on a valid new owner. | RST-01, RST-02, Q-03, CSR-06 |
| Active bit drift | Check the bitmap bitwise from every merged depth, including untouched queues and same-edge replacement. | `ACTIVE_DRIFT` on a flipped untouched bit. | Q-04 |
| Misaligned sample | Every active edge carries a batch and the current epoch. | `SAMPLE` on a mixed-epoch batch. | RST-01, RST-02 |

Every isolated corruption has a legal neighbor. The SV bench requires the
named diagnosis on the injected edge and fails for a missing trigger, a
different diagnosis, sample-count error or nonempty shutdown. Resource and
queue drain are checked inside the live scoreboard.

## Required coverage and replay

The required overlap cross is publication target's old depth (empty,
singleton, multiple) × publication-only, same-qid or different-qid overlap
× accepted physical dispatch mask. Publication-only requires the zero mask.
An overlap requires a nonzero mask and a same-qid overlap requires an old
head. If a mask selects multiple egresses, a same-qid hit means one accepted
selection names the publication qid. With four classes per egress, a
different-qid overlap is reachable even when the publication's egress
dispatches. Empty attempts remain a separate required witness. Full queue
occupancy has no separately owned publication descriptor. The near-full bin
requires such an owner.

Also require the complete no-publication mask set, each queue dispatch, each
legal ECN/mark combination, and fresh, within-epoch reused and after-reset
reused IDs for zero, middle and highest ID. An asserted mark is legal only
with ECT(0) or ECT(1). Required state witnesses are descriptor saturation,
near-full exchange, empty publication attempt, live reset and cleanup.
The scoreboard gates all 130 primary and 50 small reachable bins from
checked observations. Covergroups sample the overlap and ownership crosses.

Run seeds 17, 31, 53, 67, 89, 113, 149 and 197 plus exact seed-17 replay
per profile, each with at least 2,048 active edges. An active edge has a
checked publication or accepted dispatch. The SV replay comparator checks
every sealed sample, including reset, selections, validity holes and views,
with a separate simulation process for the replay. Preparation PASS
requires 100% of the required reachable bins across the campaign. The
directed coverage sweep closes the finite crosses while the random cases
add varying ownership, depth, metadata, selection and reset sequences.
