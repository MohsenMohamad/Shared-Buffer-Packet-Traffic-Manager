# Queue verification plan

[Queue records](../spec/multi-egress-interfaces.md#queue-and-binding-records)
define the packed boundary. [Observer identity](../spec/verification.md#observer-owned-identity)
defines the independent model. See the [coverage plan](plan.md#directed-multi-egress-qualification-obligations)
and [formal properties](../spec/formal.md#required-proof-families).

## Expected transactions

| Record | Primary / small bits | Expected source |
| --- | --- | --- |
| Stored metadata | 58 / 45 | Capture ingress, tag, length and ECN. Take first cell and count from the assigned chain. Derive mark from pre-edge queue credit and policy. |
| Publication | 71 / 52 | Next edge after the global good-final-write grant. Use its capture, reserved descriptor and expected queue. |
| Head | 67 / 49 | Front of the publication FIFO at the physical queue index. |
| Binding | 71 / 52 | Selected old FIFO head at the physical egress index. Use the complete metadata from that FIFO entry. |
| Dispatch | 13 / 7 | Same committed binding edge and physical lane. Compare the popped queue and descriptor. |

Capture assigns a 64-bit sequence per physical ingress and epoch, including
frames later rejected or aborted. Header service uses the oldest unserved
capture. A legal actual grant associates a free descriptor with that capture.
Check all grants against the pre-edge free set. Release only on frame-final
acceptance or abort cleanup. Queue tests model capture, admission, final writes,
selection, slots and retirement. Their ledger supplies these facts independently.

Select expected entries by queue and physical egress before reading observed
descriptor IDs. An opaque tag may repeat across frames or epochs. Use the
ledger identity for accounting and compare each compact field where exposed.
Treat ID zero as valid and disregard payload under clear presence.

## Edge and failure rules

Sample actual publication, pop and binding at the rising edge with pre-edge
heads and caller controls. Check complete presence arrays, including holes.
Compare settled head, depth and activity after the edge. A sampled RTL action
never supplies its own expected result. Missing required observations fail.

Dispatch only an old head. A singleton exchange leaves the new entry alone.
A longer exchange exposes the old successor. Keep each physical egress lane
distinct during concurrent pops. Allow same-edge retirement and other work
from pre-edge state. Reject early reuse and stale publication. Local reset
suppresses actions and clears live state. Reopen capture numbering in a new
observer epoch. Raw reset release and RAM response timing belong to integration.

## Proof obligations

Bind FP-QUEUE and FP-ORDER to the small production geometry first. Use an
independent FIFO and explicit F01 top-level inputs. Assume owned unpublished
descriptors, one legal publication, and eligible selections from available
slots. The upstream caller must guarantee ownership and publication timing.
Scheduler and TX must guarantee legal lane and slot selection. Keep stalls
arbitrary in safety. Compare compact metadata for live heads and bindings.
Prove merged count and FIFO updates, uniqueness, reset and active coherence.
Cover empty publication, both exchange lengths, concurrent egresses, capacity
followed by drain and reuse, and active reset. Track safety and cover separately.

## Coverage and checker mapping

| Frozen obligation | Compact witness and observed verdict |
| --- | --- |
| All legal depth × overlap × dispatch masks | Keep the full cross. Read publication and physical pop presence from the checked commit batch. |
| Empty selection, singleton exchange and longer exchange | Keep every case. Reject empty bypass, a lost replacement, and the old head substituted for the successor during concurrent binds. |
| Dispatch masks, holes, highest lane and all queue coordinates | Keep every mask and queue. Reject a lost high lane, a swapped physical lane, and a wrong descriptor carrying another live frame's fields. |
| Fresh ID and reuse by ID class | Cross ID zero, middle and highest with fresh, retired and reset reuse. Reject early reuse on the edge returning the same descriptor. |
| ECN and metadata | Keep six legal ECN/mark combinations. Check every present compact field on publication, head and binding. Reject stale metadata and a corrupted binding length. |
| Saturation, near-full exchange, retirement and cleanup | Keep the sampled pre-edge ownership rules. Check descriptor returns against the modeled bound-slot head or abort completion. |
| Live reset, unaffected queues and sampling | Keep reset discard and active-map checks. Reject commit presence under reset and missing, repeated or mixed-edge samples. Ignore absent payload. |
| Opaque tag reuse and capture association | Bind distinct ledger frames with equal tags together. Reject and abort captures before a later grant and check its physical ingress sequence. |
| TX lookahead | Accept a binding with 16 old beats remaining. Reject it with 17, even alongside retirement. Accept it on the following edge. |

## Full-owner migration

| Old comparison | Independent compact comparison |
| --- | --- |
| Grant frame tuple and owner | Allocate observer epoch and sequence from capture lane and first-beat order. Match a decision to the oldest unserved capture. Check route and reservation before associating its actual descriptor. |
| Publication owner | Predict the publication from the modeled final-write ledger. Compare presence, qid, descriptor and wire metadata against both the offer and accepted append. |
| Head owner | Use the physical queue index and compare descriptor plus all stored metadata to that FIFO entry. Compare presence, depth and activity independently. |
| Dispatch owner and length | Compare qid and descriptor on the expected physical lane. Compare length and the other metadata in the co-edge binding against the expected old head. |
| Return owner | Match modeled cell and frame returns to accepted final-beat flags, physical lane and cell address. Match the descriptor to the pre-edge bound-slot or cleanup owner. Check abort ingress against the capture ledger. |
| Event epoch from a record | Track epoch and sequence in the observer. Check cycle and commit pairing at sampling. Reset discards the ledger and the FIFO. |

The queue fixture uses one abstract first capture and one admission decision
at a time. The modeled final write supplies first cell, count and marking
policy. The queue checker predicts mark using pre-edge credit. TX
retirement uses accepted modeled cell/frame events. Integrated ingress
capture, physical cell assignment, slot writes, RAM, TX and raw reset
have their own observation boundaries.
