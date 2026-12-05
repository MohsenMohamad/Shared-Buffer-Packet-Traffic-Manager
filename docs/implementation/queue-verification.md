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
