# Queue RTL handoff

`tm_queues` holds the publication-ordered FIFO for each egress and class.
Select primary or small with the existing `PROFILE` parameter.
A queue coordinate is `egress * 4 + class`.

| Port | Valid fields and sampling |
| --- | --- |
| `clk`, `rst_n` | Sample events on the rising edge. Assert reset asynchronously and release it synchronously after at least two rising edges in reset. |
| `publication` | When `present` is high before the edge, accept the complete publication record on that edge. The upstream slot supplies at most one publication per edge. |
| `select_head[e]` | When `present` is high before the edge, attempt a binding of `traffic_class` on physical egress `e`. A valid old head commits on that edge. An empty selection has no effect. |
| `published` | Sample on the acceptance edge. With `present` high, this is the complete input publication in the existing observation format. |
| `binding[e]` | Sample on the binding edge. With `present` high, this is the old head's owner, first cell, cell count, length, original ECN and mark request. |
| `dispatched[e]` | Sample on the binding edge. With `present` high, this is the binding's owner and length in the existing observation format. |
| `head[q]`, `depth[q]`, `active[q]` | After the edge has settled, these describe the merged queue. Head payload is valid with `head[q].present`. Depth and activity are always defined after reset. |

Lanes retain physical indices, including holes. Ignore payload on absent
records. Capture edge events before state changes, then read the settled queue
views. Packet, CSR and observation encodings use the existing ABI.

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
  during a stall. The destination captures the full
  binding record on the same edge and owns it until accepted frame-final.
- Publication and binding leave allocation and reservation credit unchanged.
  The TX and abort paths signal returns and credit releases separately.
- Admission owns DROP, WAIT and rejection outcomes. A malformed
  publication or reuse of a live descriptor is an illegal caller input. Designer assertions
  check publication fields and reuse of queued IDs. The producer remains
  responsible for ownership outside the queue, including RX, TX and abort.
- Reset discards queue validity and depth and suppresses event presence.
  Link and metadata arrays retain their bits. Every reachable successor
  comes from a new live append, and each newly reachable head has been
  published or refilled in the new epoch. The coordinator flushes the
  publication slot, TX bindings and control state, and coordinates pool
  and memory-response reset. Work resumes after initialization and RUN enable.
