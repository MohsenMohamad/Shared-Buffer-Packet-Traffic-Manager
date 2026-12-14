# Multi-egress interface declarations

The [behavior contract](multi-egress-traffic-manager.md) defines packet and
control behavior. This document defines production records and the register
map. The [payload memory](payload-memory.md) and [observation contract](verification.md#raw-edge-observations)
define the remaining boundaries. See [ingress connections](ingress.md#connections)
for policy inputs, reservation lanes and RX commit signals.

## Profiles and encodings

| Parameter or width in bits | Primary `PROFILE=0` | Small `PROFILE=1` |
| --- | ---: | ---: |
| Ingresses / egresses / classes per egress | 4 / 4 / 4 | 2 / 2 / 4 |
| Queues / cells / descriptors | 16 / 1,024 / 256 | 8 / 16 / 8 |
| Declared frame bytes | 60–1,536 | 60–192 |
| Ingress ID `R` / egress ID `T` / class ID | 2 / 2 / 2 | 1 / 1 / 2 |
| Queue ID `Q` / cell address `C` / descriptor ID `D` | 4 / 10 / 8 | 3 / 4 / 3 |
| Cell count `K` / descriptor count | 11 / 9 | 5 / 4 |
| DRR deficit | 13 | 13 |

Both profiles use 64-bit beats, 64-byte (512-bit) cells, two captured beats,
four staging cells including assembly, eight disposition entries per ingress,
six prefetch cells including outstanding reads and the serialized cell, and
two bound frame slots per egress. `MEM_RD_LATENCY` is 1 (default) or 2.
`PROFILE` defaults to 0. Other geometry and payload width overrides must
match the selected profile. Unsupported selectors, geometry, payload widths
and latencies each fail at their corresponding elaboration guard.

Indices use at least one bit and otherwise `ceil(log2(size))`. Counts
include the full pool, using at least one bit and otherwise
`ceil(log2(size+1))`. All internal IDs are zero-based. Raw route and class
are compared at full width before forming a queue ID. Class is in 0–3,
destination is in 0–`N_TX-1`, and `qid = 4*destination + class`.

## Packet ports

The packet ports are packed records and one-bit-per-port ready vectors.
For an array of records of width `W`, physical lane `i` occupies
`[W*i+W-1:W*i]`. Valid or ready bit `i` belongs to physical port `i`.
Handshake means valid and ready on the same rising edge. The disposition
has no ready input. A record with valid zero is absent, and its payload is
irrelevant. The first captured input beat supplies metadata and later
beats' metadata is ignored. Valid egress output holds the entire record
through stalls, and the metadata repeats on each beat.

| Port or record | Packed field | Primary bits | Small bits |
| --- | --- | --- | --- |
| `ingress`, 124 bits per port | valid / data / keep / last | 123 / 122:59 / 58:51 / 50 | Same |
| | length / raw destination / raw class / tag / original ECN | 49:34 / 33:26 / 25:18 / 17:2 / 1:0 | Same |
| `egress` | valid / data / keep / last | 114 / 113:50 / 49:42 / 41 | 112 / 111:48 / 47:40 / 39 |
| | ingress ID / egress ID / class | 40:39 / 38:37 / 36:35 | 38 / 37 / 36:35 |
| | length / tag / original ECN / mark request | 34:19 / 18:3 / 2:1 / 0 | Same |
| `disposition`, 52 bits per port | valid / code / length / raw destination / raw class / tag | 51 / 50:48 / 47:32 / 31:24 / 23:16 / 15:0 | Same |

The independent beat type packs data at 72:9, keep at 8:1 and last at 0.
The ingress metadata type packs length at 49:34, destination at 33:26,
class at 25:18, tag at 17:2 and original ECN at 1:0. Within data, byte
`i` is at `[8*i+7:8*i]` and keep bit `i` qualifies that byte. The ordered
bytes `00 11 22 33 44 55 66 77` form `64'h7766554433221100`.
Lengths 65–72 have final keeps `01 03 07 0f 1f 3f 7f ff`.
Lengths 60, 64, 192 and 1,536 have final keeps `0f ff ff ff`.
Original ECN uses `00` Not-ECT, `01` ECT(1), `10` ECT(0), `11` CE.
Mark request is separate and the TM preserves packet bytes.

| Code | Disposition |
| ---: | --- |
| 0 | COMMITTED |
| 1 | BAD_ROUTE |
| 2 | BAD_LENGTH |
| 3 | QUEUE_LIMIT |
| 4 | NO_DESCRIPTOR |
| 5 | NO_CELLS |
| 6 | FRAME_ERROR |
| 7 | Reserved |

<a name="memory-and-frame-identity"></a>
<a name="edge-observation"></a>
<a name="observation-wire-layout"></a>

See [fixture compatibility](../implementation/multi-egress-contract-migration.md#scoped-compatibility)
when using declaration or replay fixtures.

## Queue and binding records

The production owner is the live descriptor, its queue coordinate and its
physical ingress. A grant establishes that association. It stays fixed
through RX, publication and binding until accepted frame-final or completed
abort cleanup. Reset invalidates all owners. IDs returned on an edge become
allocatable on the next edge. The opaque tag is copied and may repeat.

Pack the fields in the listed order from most to least significant bit.
Widths use [profile geometry](#profiles-and-encodings). A lane index supplies
its implicit coordinate. Presence is one bit and qualifies the entire record.
ID zero is valid. Ignore payload when presence is clear.

| Record | Fields from high to low | Primary bits | Small bits |
| --- | --- | ---: | ---: |
| Stored metadata | ingress (`R`), tag (16), first cell (`C`), cell count (`K`), length (16), original ECN (2), mark request (1) | 58 | 45 |
| Publication | present, qid (`Q`), descriptor (`D`), stored metadata | 71 | 52 |
| Head, indexed by qid | present, descriptor (`D`), stored metadata | 67 | 49 |
| Binding, indexed by egress | present, qid (`Q`), descriptor (`D`), stored metadata | 71 | 52 |
| Dispatch, indexed by egress | present, qid (`Q`), descriptor (`D`) | 13 | 7 |

The descriptor address and queue coordinate supply descriptor and qid for
stored metadata. Cell count encodes the number of cells in the published
chain. First cell names its first assigned address. The queue coordinate of
a binding or dispatch belongs to its physical egress lane. RX ingress and
original ECN come from the admitted frame. Sample mark request at publication
using [pre-edge queue credit](multi-egress-traffic-manager.md#ecn-control-and-counters).
Epoch and frame sequence are absent from production queue storage, binding
payloads and the [payload-memory interface](payload-memory.md).

| Boundary | Presence and sampling |
| --- | --- |
| Publication | One unbackpressured record on the edge after a good final write. The producer presents it before the edge and the queue accepts it on that edge. |
| Head | Present for a nonempty queue. Select from the settled pre-edge view. The post-edge view reflects merged append and pop and is selectable on the next edge. |
| Binding | Present only for a committed old-head pop with a destination frame slot available under the binding rule. Capture the complete record exactly once on the binding edge, with a physical destination selected by the implementation. |
| Dispatch | Present on the same committed edge as its binding. Sample the actual popped qid and descriptor. The matching binding carries length and the other attributes. |

A tentative scheduling choice has no binding or dispatch presence. A
publication cannot supply its own same-edge binding. Suppress presence
during local reset. The [observer](verification.md#observer-owned-identity)
joins these records to ingress captures.

A binding that coincides with acceptance of the only bound frame's final beat
settles as the logical active owner with an empty logical next slot. The new
owner may emit starting on the following edge, subject to payload readiness.
Expose the actual destination writes, captured records and ownership controls
to the [raw edge observer](verification.md#raw-edge-observations). Physical slot
indices can be normalized to logical roles using observed controls and state.

### Scheduler and TX handoff

| Owner | Handoff and sampling |
| --- | --- |
| Scheduler | Own both frame bindings, logical active and next, and active remaining beats. Use the pre-edge owners and remaining count. Commit binding and dispatch with the old-head pop. Expose the complete capture and physical slot writes and controls. Observe settled owners and remaining beats after the edge. |
| TX | Use pre-edge logical owners and the committed binding order. Drive accepted beat and accepted frame-final per egress from the actual stream handshake. Own outstanding read routes, the six data slots and serialization. |
| TX returns | On each physical egress lane, present the pre-release cell address, qid and descriptor at accepted cell-final. Assert the frame-final qualifier to return that descriptor on the same beat. |
| Cleanup returns | Use the independent cleanup lane at index `N_TX` in the sampled return vectors. Cleanup owns its reclaimed cell and final descriptor/credit return. |

An accepted frame-final is an accepted beat. Sample TX feedback and actual
pool return inputs on the committing edge. Keep holes in the physical lanes.
Settled promotion supplies work starting on the following edge. See the
[payload-memory contract](payload-memory.md#fixed-latency-and-routing)
and [raw observations](verification.md#raw-edge-observations).

## AXI4-Lite register map

Byte addresses and data are each 32 bits. WSTRB has one bit per byte lane,
and AWPROT/ARPROT are three bits each, accepted without interpretation.
All map words use four-byte alignment. AW and W may arrive independently.
Read and write each permit one outstanding request with stable responses
held until accepted. Apply the completion bound in the behavior contract.

The response is `OKAY=00`, `SLVERR=10` or `DECERR=11`. An absent word
is DECERR even when unaligned. Within an allocated word, an unaligned access
is SLVERR. Aligned mapped writes with zero strobe succeed without side
effects, including on read-only words. All other writes to read-only words,
reads of the write-only trigger, and reserved or invalid merged values
return SLVERR. Error reads return zero. Unlisted read bits return zero.
Merge strobed bytes with the pre-edge value, using zero as the base for
the trigger. Reject the entire operation if any reserved bit of that
merged value is set, or if resulting field, cross-register or state
constraints fail.

### Global words

| Address | Name | Access | Bits and reset value |
| --- | --- | --- | --- |
| 0x0000 | ABI_VERSION | RO constant | 31:0 = 2 |
| 0x0004 | RUN | RW | bit 0 enable, reset 0 |
| 0x0008 | STATUS | RO live | bit 0 idle, bit 1 initialized, bit 2 snapshot valid, reset 0 |
| 0x000c | ADMISSION | RW policy | bit 1 dynamic, bit 0 reserved and read-zero, reset 0 (static) |
| 0x0010 | SNAPSHOT | WO | bit 0 trigger, merge base 0 |
| 0x0014 / 0x0018 / 0x001c | Unreserved credit / physical free cells / free descriptors | RO live | low `K` / `K` / descriptor count bits, zero before initialization, full pool at initialization |
| 0x0020 / 0x0024 / 0x0028 | Same three pool counts | RO snapshot | same bit ranges, reset 0 |

Policy writes require `RUN=0` and idle. RUN 0→1 requires initialization
and idle and fills enabled balances. RUN 1→0 requires idle, including
empty captured data, queued capture heads, contexts, dispositions and internal
work. Legal RUN transitions and idle policy writes, including mode changes,
preserve each egress's rotating class cursor independently. Hardware reset
initializes those cursors to zero. A write preserving RUN has no state
transition. The same AXI error precedence applies during RUN transitions. STATUS idle
is asserted when initialized and all owned work and ingress/disposition
state are empty, regardless of RUN. Committing a trigger with bit zero
set captures all counters and listed snapshot occupancies from the
pre-edge state and sets snapshot valid. A trigger with bit zero clear
has no effect. Snapshot is legal while running. A coincident read samples
the previous snapshot. Either word may be read first and both halves
remain stable until the next trigger or reset. Snapshot reset is all zero
and each published counter saturates at `2^64-1`.

### Admission discovery

Software reads `ABI_VERSION` at 0x0000 before using admission controls.
Version 2 requires DROP and supports static or dynamic thresholds.
Version 1 defines a writable WAIT bit at ADMISSION[0]. Software targeting
version 2 writes bit 0 as zero. The register address and dynamic bit stay
at 0x000c and bit 1.

| ADMISSION write while policy writes are allowed | Response and effect |
| --- | --- |
| Byte 0 is strobed and data bit 0 is set | SLVERR. Preserve the entire pre-edge word, including dynamic. |
| Byte 0 is masked | Ignore data bits 0 and 1. Apply the reserved-bit rule to every strobed byte. |
| All strobes are zero | OKAY. Preserve the entire word. |
| Byte 0 is strobed, bit 0 is zero and reserved bits pass | Update dynamic from bit 1. |

### Queue words

Base `0x1000 + 0x100*(4*egress+class)`, with implemented coordinates
`egress=0..N_TX-1`, `class=0..3`.

| Offset | Name | Access | Field bits | Legal value and reset |
| --- | --- | --- | --- | --- |
| 0x00 | Static limit | RW policy | 10:0 | 0–`N_CELL`, reset `N_CELL` |
| 0x04 | Protected minimum | RW policy | 10:0 | 0–`N_CELL`, sum across queues ≤ `N_CELL`, reset 0 |
| 0x08 | Alpha | RW policy | 12:0 | 0–4,096 encoded as A/256, reset 0 |
| 0x0c | Quantum | RW policy | 12:0 | 64–4,096 bytes, reset `MAX_FRAME_BYTES` |
| 0x10 | Bucket enable | RW policy | 0 | 0 or 1, reset 0 |
| 0x14 | Bucket rate | RW policy | 19:0 | Q16.16, 0–0x80000 encoded, reset 0x80000 |
| 0x18 | Bucket capacity | RW policy | 15:0 | 0–65,535 bytes, reset `MAX_FRAME_BYTES` |
| 0x1c | ECN enable | RW policy | 0 | 0 or 1, reset 0 |
| 0x20 | ECN threshold | RW policy | 10:0 | 1–`N_CELL` cells, reset 1 |
| 0x24 / 0x28 / 0x2c / 0x30 | H / queue depth / high-water H / high-water depth | RO live | low `K` / descriptor count / `K` / descriptor count bits | reset 0 |
| 0x34 / 0x38 / 0x3c / 0x40 | Same four occupancy values | RO snapshot | same bit ranges | reset 0 |
| 0x48 + 8*i, +4 high | Queue counters | RO snapshot | 31:0 per word | reset 0 |

The queue counters in index order are admitted, published, BAD_LENGTH,
QUEUE_LIMIT, NO_DESCRIPTOR, NO_CELLS, FRAME_ERROR, dispatched, retired
frames, retired bytes and mark requests. Publication accounts for
COMMITTED. BAD_ROUTE has no valid queue coordinate.

### Egress words

Base `0x2000 + 0x100*egress`, with `egress=0..N_TX-1`.

| Offset | Name | Access | Field bits | Legal value and reset |
| --- | --- | --- | --- | --- |
| 0x00 | Scheduling mode | RW policy | 1:0 | 0 pure DRR, 1 packet RR, 2 strict priority plus DRR, reset 0 |
| 0x04 | Strict class | RW policy | 1:0 | 0–3, reset 0 |
| 0x08 | Bucket enable | RW policy | 0 | 0 or 1, reset 0 |
| 0x0c | Bucket rate | RW policy | 19:0 | Q16.16, 0–0x80000 encoded, reset 0x80000 |
| 0x10 | Bucket capacity | RW policy | 15:0 | 0–65,535 bytes, reset `MAX_FRAME_BYTES` |
| 0x18 + 8*i, +4 high | Egress counters | RO snapshot | 31:0 per word | reset 0 |

An enabled queue or egress bucket requires a positive rate and capacity
at least `MAX_FRAME_BYTES`. Validate that dependency on a write to any
of the three bucket words. Configure rate and capacity before enabling
when the current settings are insufficient. Egress counter index order
is accepted beats, bytes, frames, valid-without-ready cycles,
ready-without-valid cycles.

### Ingress counter words

Base `0x3000 + 0x400*ingress + 0x80*bucket`. Ingress is
`0..N_RX-1`. Buckets 0–3 denote valid raw class and bucket 4 is
unclassified, regardless of the destination. Every word is RO snapshot,
reset zero. The low word is at offset `8*i`, and the high word at
`8*i+4`. Ingress counter index order is captured beats, captured valid
bytes, captured TLASTs, admitted, published, BAD_ROUTE, BAD_LENGTH,
QUEUE_LIMIT, NO_DESCRIPTOR, NO_CELLS and FRAME_ERROR.

### Address separation and split words

Primary queue bases run from 0x1000 to 0x1f00, and small from 0x1000
to 0x1700. Egress bases end at 0x2300 and 0x2100. The last implemented
ingress bucket bases are 0x3e00 and 0x3600. Occupied offsets end at
0x9c per queue, 0x3c per egress and 0x54 per ingress bucket. Each maximum
is below its stride, the five ingress buckets fit within an ingress
stride, and the four address regions are disjoint. Invalid coordinates
return the unmapped sentinel `0xffffffff`. Address helpers may also
construct holes within a valid coordinate's stride for decode testing.
The map has 1,135 primary words and 573 small words.

For example, queue (0,0) admissions `0x01234567_89abcdef` read as low
`0x89abcdef` at 0x1048 and high `0x01234567` at 0x104c.
Publications `0xfedcba98_76543210` use 0x1050 and 0x1054.
Live H at 0x1024 and snapshot H at 0x1034 use distinct words.
