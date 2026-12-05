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

## Reset and restart

Asserted local reset suppresses read and write enables and prefetch writes.
It clears the issue pipeline's valid entries and invalidates bindings,
prefetch slots, outstanding reservations and serialized work. Initialization
restores six free slots per egress. Reset leaves the RAM contents intact.

Bytes from a pre-reset issue may still arrive on `read_data`. With no live
due entry they cause no capture, credit change or TX output. An old bus value
may also remain visible until a new due word. The fixed latency still governs
each new accepted issue. The first legal new read is the first rising edge
after RUN is enabled, a new frame has bound on a prior edge, and pre-edge read
and slot eligibility holds. New RX traffic must first capture, write and
publish. There is no extra RAM drain interval. See the
[reset release sequence](reset-timing.md#production-release).
