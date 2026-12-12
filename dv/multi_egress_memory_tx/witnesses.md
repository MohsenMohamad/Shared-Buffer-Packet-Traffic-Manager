# Memory and TX witnesses

Use every row in primary (4×4, 1,024 cells, 256 descriptors, 60–1,536 B)
and small (2×2, 16 cells, 8 descriptors, 60–192 B), at L=1 and L=2.
One cell holds eight 64-bit beats. Six slots per egress include the
serializer and reservations. The right column gives a legal neighbor.

| Risk | Literal calculation or edge sequence | Legal neighbor |
| --- | --- | --- |
| Byte order and lengths | 00 11 22 33 44 55 66 77 → 7766554433221100. Lengths 60–73, 127–129, max−1, max. 65–72 yield keeps 01,03,07,0f,1f,3f,7f,ff. Compare every used byte and all metadata on every valid edge. | 64 ends at byte 63 with ff. 65 returns cell one on bytes 56–63, then cell two and descriptor on byte 64 with 01. |
| MEM-09 first cell | Issue t, capture t+L, offer t+L+1 with ready low. Valid remains asserted with the full record held. | With later issue and hence no buffered cell yet, idle is legal. |
| MEM-09 handoff | Serializer accepts bytes 56–63 at e. With cell two buffered before e, offer byte 64/01/last at e+1 even with ready low. | At serializer boundary, capture on c=e still offers at e+1. For c>e, idle until c+1 then hold the partial final beat. |
| Untagged RAM | Issue A,B,–,C at t..t+3. L=1 writes A,B,–,C at t+1..t+4. L=2 writes A,B,–,C at t+2..t+5. Reservation route survives independently of data, including identical A/B images. | At the bubble drive an old plausible word and write nothing. |
| Credits | (free,outstanding,buffered) changes by (−I+R,+I−C,+C−R). From (0,1,5), C+R → (1,0,5) while another port issues and RX writes elsewhere. From (1,1,4), I+C+R → (1,1,4). | L=2 consecutive issues allow two outstanding. Hold retirement back one cycle and conserve all six slots. |
| Full slots | Primary length 449 uses eight cells. Stall to fill all six slots, accept the current cell-final with an unread cell waiting, then issue with returned credit on the following edge. | Small 129+192 uses six cells. The 17-beat first frame can bind its successor at 16 remaining after one beat, while it still owns three cells. There is no seventh unread cell. |
| MEM-08 | Tie after reset goes to 0. With cursor 1, mask {0,1} goes to 1. With cursor 2 in primary, mask {0,3} goes to 3. Cursor holds through a no-grant gap or idle RUN disable/re-enable. Oldest unread owner wins within each port. | Sole late requester wins across holes and wraps. Continuous eligibility from edge a must win by a+N_TX−1 inclusive. A stalled full egress cannot block its peers. |
| Binding | At 17 remaining, successor is absent. At 16 or 15 it may bind. A new binding cannot issue until its next edge. Old held final cannot promote while blocked. | Sole-owner final acceptance plus new binding settles new active. Prebound next promotes on final acceptance, including a due write to next on that edge. |
| Links | Chain top→0→middle, plus distinct interleaved descending chains. Read nonfinal uses the committed successor; tail lookup data is poison. Do independent append, TX and abort lookups on one edge on distinct chains. | Reuse returned cell on a later edge in a different frame while the original descriptor remains active. Distinct-address RX write overlaps TX issue. |
| Returns | Accept cell-final on all physical lanes; frame-final qualifier only at descriptor retirement. Include modeled cleanup at lane N_TX. | Holes stay at their physical indices. With ready low a final offer returns nothing. |
| Reset | Assert between edges near binding, issue, pending response, due capture, full, partial serialization, held cell-final, held frame-final and promotion. Hold over two rising edges. Old RAM/due bus words cause no capture, credit, offer or return. | Rebind the same IDs and tags with distinctive bytes after initialization and RUN. Read on the first eligible edge. |

The 65-byte late-capture witnesses use the serializer boundary. In composed
TX, if the second cell has yet to issue on the first beat acceptance at a,
it captures by a+N_TX−1+L ≤ a+5. The first cell cannot retire before a+7.
See [verification](../../docs/spec/verification.md#tx-presentation-and-arbitration).

Contract anchors
[RAM, slots and arbitration](../../docs/spec/payload-memory.md),
[framing](../../docs/spec/multi-egress-interfaces.md#packet-ports),
[handoff](../../docs/spec/multi-egress-interfaces.md#scheduler-and-tx-handoff),
[reset](../../docs/spec/reset-timing.md#production-release), and
[MEM-08 and MEM-09](../../verification/requirements.json).

The frozen small full-slot witness used 192+192 bytes. A 192-byte active
frame must accept eight beats before binding at 16 remaining. That already
retires one of its three cells and leaves at most five resident slots after
binding. The corrected 129+192 witness follows the
[pre-edge handoff window](../../docs/spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping).
The directed rerun uses both profiles and both latencies.
