# Payload memory

The shared payload store has one synchronous read port and one write port.
Each command is accepted on a rising TM edge when enabled. There is no ready
signal. The commands may coincide at distinct addresses. Ownership prohibits
same-address read and write on an edge.

| Signal | Direction at TM | Primary bits | Small bits | Meaning |
| --- | --- | ---: | ---: | --- |
| `read_enable` | Output | 1 | 1 | Sample a read on this edge. |
| `read_address` | Output | 10 | 4 | Physical cell address, meaningful with read enable. |
| `write_enable` | Output | 1 | 1 | Sample a write on this edge. |
| `write_address` | Output | 10 | 4 | Physical cell address, meaningful with write enable. |
| `write_data` | Output | 512 | 512 | Complete cell, meaningful with write enable. |
| `read_data` | Input | 512 | 512 | Sample only for a live issue due on this edge. |

If grouped, read packs enable above address (11 / 5 bits). Write packs
enable, address, then data (523 / 517 bits). Byte `i` uses `[8*i+7:8*i]`.
Byte zero is first. Writes have no byte strobes. Read data carries only
payload. There is no returned enable, address, owner, epoch or sequence.
The response has no ready signal.

## Fixed latency and routing

| Configured latency | Issue and reserve | Capture due data | First eligible for TX |
| --- | --- | --- | --- |
| 1 | `t` | `t+1` | `t+2` |
| 2 | `t` | `t+2` | `t+3` |

A read samples the contents at the accepted address on issue edge `t`.
RAM makes those bytes stable for sampling on `t+L`. Data on other edges
is unspecified. Each live issue reserves one exact prefetch slot at `t`.
TX delays a valid bit and that reservation's route by `L` edges. The route
identifies the egress and one of its six slots (3 slot bits, values 0–5).
The slot state associates the reservation with its bound descriptor and cell
position through retirement. A bubble delays an invalid entry. Consecutive
issues preserve distinct routes and capture on consecutive edges. On a due
edge, the live route enables the actual prefetch write to that reserved
slot. TX can use its bytes from the next edge, subject to binding order
and earlier beats. The RAM bus alone has no transaction validity.

For each egress, `free + outstanding + buffered = 6`. Buffered includes the
cell being serialized. A new issue moves one free slot to outstanding.
A due capture moves that same slot from outstanding to buffered. An accepted
cell-final beat moves a buffered slot to free. Apply all same-edge deltas.
A full egress at the start of the edge cannot issue even if it retires a cell
on that edge. A due capture consumes no new credit. An egress cannot use
another egress's slots.

### Read selection

The global read arbiter has one cursor over physical egresses.
It is separate from each scheduler's class cursor.

| Pre-edge condition or action | Rule |
| --- | --- |
| Read eligibility | RUN is enabled and local initialization is complete. The egress has a free data slot and a next unread cell in a previously bound frame. Issue from the oldest bound frame with an unread cell. |
| One or more eligible egresses | Issue for the first eligible egress in cyclic order from the cursor. Advance the cursor to the port after the winner. |
| No grant | Hold the cursor. Legal idle RUN disable, policy changes and RUN enable preserve the cursor. |
| Local reset | Set the cursor to port 0. |

With functioning storage and RUN enabled, serve a continuously eligible
egress within `N_TX` arbitration edges, counting its first eligible edge.
A binding committed on edge `b` can first supply a read on `b+1`.
Neither a tentative choice nor a slot freed on the issue edge supplies eligibility.

### TX presentation

| Transition | Earliest eligible edge |
| --- | --- |
| First beat of a returned cell | The edge after due capture at `t+L`, once earlier beats have been accepted and earlier frames have retired. |
| Another beat of the same cell | The edge after acceptance of the preceding beat. |
| Handoff to the next cell | The edge after acceptance of the previous cell's final beat, if the next cell is buffered before that edge. |
| Promotion to logical active | The edge after the old frame's final acceptance, subject to payload readiness. |
| Restart | Apply the same binding, issue, capture and eligibility rules to new work. |

An eligible beat belongs to the pre-edge logical active frame. Its data is
buffered before the edge. A continuously eligible beat must eventually be
offered while RUN stays enabled, independently of sink ready. Before a new
offer, bubbles are allowed outside the balanced throughput measurement window.
Hold valid and the full offered record until acceptance or local reset.
The [balanced throughput requirement](multi-egress-traffic-manager.md#profiles-and-target)
applies to every measured edge of that workload.

## Cell links

| Owner | Committed action |
| --- | --- |
| RX | Select the staged write and decide the chain update. Supply the predecessor and allocated successor on the committed write edge when extending a chain. |
| Memory and TX | Store the append on that edge. Provide independent TX and abort lookups. TX samples the link for the issued address on a nonfinal read issue. |
| Abort cleanup | Select the abort grant and lookup address. Use the abort lookup for traversal and commit cleanup returns. |

One append and both lookups can occur on the same edge for distinct live
chains. A first-cell write has no predecessor to update. A last-cell issue
does not consume a link. A standalone TX caller may supply the link lookup.

## Reset and restart

Asserted local reset suppresses read and write enables and prefetch writes.
It clears the issue pipeline's valid entries and invalidates bindings,
prefetch slots, outstanding reservations and serialized work. Initialization
restores six free slots per egress. Reset leaves the RAM contents intact.

Bytes from a pre-reset issue may still arrive on `read_data`. With no live
due entry they cause no capture, credit change or TX output. An old bus value
may also remain visible until a new due word. Each new issue uses the fixed
latency. Apply normal read arbitration to the first eligible edge after RUN
enable and prior-edge binding. New RX traffic first captures, writes and
publishes. There is no extra RAM drain interval. See the
[reset release sequence](reset-timing.md#production-release).
