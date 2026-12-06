# Queue RTL handoff

`tm_queues` holds the publication-ordered FIFO for each egress and class.
Select primary or small with the existing `PROFILE` parameter.
A queue coordinate is `egress * 4 + class`.

| Port | Valid fields and sampling |
| --- | --- |
| `clk`, `rst_n` | Sample events on the rising edge. Component reset is local. Assert it asynchronously and release it synchronously after at least two rising edges in reset. |
| `publication` | With `present` high, accept qid, descriptor and metadata on this edge. The upstream slot supplies at most one publication per edge. |
| `select_head[e]` | When `present` is high before the edge, attempt a binding of `traffic_class` on physical egress `e`. A valid old head commits on that edge. An empty selection has no effect. |
| `published` | Sample the actual append and compact publication record on the acceptance edge. |
| `binding[e]` | With `present` high, capture qid, descriptor and old-head metadata in the destination frame slot on the binding edge. |
| `dispatched[e]` | Sample the actual pop, qid and descriptor on the binding edge. |
| `head[q]`, `depth[q]`, `active[q]` | The settled view describes the merged queue. With `head[q].present` high, the lane supplies qid and the record supplies descriptor and metadata. |

Lanes retain physical indices, including holes. Ignore payload on absent
records. Capture edge events before state changes, then read the settled queue
views. Metadata packs physical ingress, tag, first cell, cell count,
length, original ECN and mark request. It occupies 58 bits in primary and
45 bits in small. Verification joins epoch and sequence from observed
capture and descriptor ownership. See the
[queue record contract](../../spec/multi-egress-interfaces.md#queue-and-binding-records).

| Old queue and events | Merged update |
| --- | --- |
| Empty and publication | Install the publication as head and tail. The earliest binding is on the following edge. |
| Singleton pop and publication | Bind the old head. Install the new descriptor and metadata as head and tail at depth one. |
| Non-last pop and publication | Bind the old head. Refill from the old successor and append at the old tail. Depth is unchanged. |
| Final pop alone | Clear activity and depth. Invalid pointers and cache data are ignored. |

## Storage and service

- A global descriptor ID can belong to any egress. Each egress link bank
  spans the descriptor ID space and stores links for its queues.
- One append writes the old tail in one bank. Each bank provides one
  successor lookup for its egress. A live read addresses a non-tail head.
  If a read and write use the same bank, their addresses differ.
- The shared register metadata store has one publication write and one
  combinational read per egress. A live refill names a previously queued
  successor. The new publication must own a different descriptor.
- Empty append and singleton exchange bypass both lookup results. Every
  other refill consumes the old successor and metadata on the pop edge.
  The cache is ready for the next binding opportunity on the following edge.

## Caller obligations

- The producer publishes once on the edge after a successful final cell
  write. It supplies an RX-owned descriptor, a completed cell chain,
  validated length and count, and the sampled ECN fields. The slot may
  accept a new final write as its old record publishes.
- The scheduler evaluates old heads, policy and destination slot capacity.
  Selection irrevocably commits a valid old head. Leave selection absent
  during a stall. The destination captures the binding record on that edge
  and owns the frame until accepted frame-final.
- Publication and binding leave allocation and reservation credit unchanged.
  The TX and abort paths signal returns and credit releases separately.
- Admission owns DROP and rejection outcomes. A malformed
  publication or reuse of a live descriptor is an illegal caller input. Designer assertions
  check publication fields and reuse of queued IDs. The producer remains
  responsible for ownership outside the queue, including RX, TX and abort.
- Reset discards queue validity and depth and suppresses event presence.
  Link and metadata arrays retain their bits. Every reachable successor
  comes from a new live append. The reset coordinator flushes the publication
  slot, TX bindings and control state, and coordinates pool and pending-read
  reset. Work resumes after initialization and RUN enable.
  [Reset release contract](../../spec/reset-timing.md#production-release)
