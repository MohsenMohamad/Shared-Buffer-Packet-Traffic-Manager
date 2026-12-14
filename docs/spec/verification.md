# Multi-egress verification

Derive independent expectations from the [behavior contract](multi-egress-traffic-manager.md)
and [public ABI](multi-egress-interfaces.md). The
[requirement catalog](../../verification/requirements.json) contains requirement IDs
and expected behavior. Associate test IDs with requirements in suite or coverage
definitions. Publish measured outcomes separately.

## Observer-owned identity

An independent observer assigns `(epoch, physical ingress, sequence)` on
each first captured beat. The sequence is unsigned 64-bit, starts at zero
per ingress in each epoch and advances once per first capture, including
later rejects and aborts. An accepted ingress `TLAST` ends capture for that
frame. Use a fresh unsigned 64-bit epoch after each reset. Keep both numbers
within their ranges for the run. If the observation boundary retains an
`epoch_id` input, the verification reset coordinator supplies the observer's
epoch and holds it throughout that epoch. The input serves observation only.

Pair header service with the oldest unserved frame on that physical ingress.
Use the actual grant to associate its descriptor and reservation with that
capture. A reject opens no live descriptor entry. Preserve the association
through publication, dispatch and bound service or abort cleanup. Associate
same-edge effects with a grant or a pre-existing owner as applicable. Release
the descriptor from the live map only at accepted TX frame-final, completed
abort cleanup or reset. Check returned IDs against pre-edge ownership and
permit allocation only from the pre-edge free set. Track ordered dispositions
per ingress even if the corresponding descriptor retires or is reused.

Build expected route, bytes and header fields from ingress captures and
expected decisions from independent policy and pre-edge models. Use actual
IDs to correlate actions after checking their legality. Use final-write order
to check publication, published FIFO order to check dispatch, and binding
order to check output. Compare actual metadata, marks and valid bytes against
independent expectations. Tags may repeat. DUT-selected routes, reported
metadata, RAM read data and expected-model cursors cannot substitute for raw
facts or expected packet content.

## Raw edge observations

Sample pre-edge signals and committed actions at the rising edge. Sample
settled head, occupancy and credit views after the edge where exposed.
Represent one observation per edge outside local reset, including empty
batches. Sample reset separately, including asynchronous assertion. Clear the
observer's live capture, reservation and pending-read maps on assertion.
The sampling may use ports or passive binds to the actual commit controls,
addresses and data. Hold a presence bit for each action in the sampled batch.
Absent payload is irrelevant and zero is a valid ID.

| Action | Facts to sample |
| --- | --- |
| Ingress capture and service | Physical lane, input valid/ready and full beat, first-capture metadata, and actual service pop, first flag, discarded flag and serviced beat. Sample both accepted captures and serviced beats. |
| Admission | Dense decision lanes in actual rotated order, each with physical ingress, grant or reject, raw header fields and valid qid when the route is legal. Sample requested count for a legal header and actual reserved count and allocated descriptor on grant. Sample rejection reason on reject. Check grants against the reservation commit and allocation controls. |
| Allocation and write | Actual cell allocation and RAM write enable, address and data. Associate the serviced RX descriptor with its cell position and final-cell flag. Check that the allocated and written address agree and that cell bytes match the captured frame. |
| Publication and queue state | Actual append and complete publication record, pre-edge queue heads used for selection, and settled head, depth and activity where exposed. |
| Dispatch and binding | On each physical egress, sample the actual pop, popped qid and descriptor, binding payload, every physical frame-slot destination write and its complete captured record, and the ownership controls and settled logical owners. Compare the binding to the expected FIFO head. |
| Read issue | Actual RAM read enable and address, selected bound descriptor, cell position, destination egress and reserved prefetch slot. Sample the actual next-link value on a nonfinal issue. Check the address against the observed cell chain and the reservation against pre-edge slot state. |
| Read capture | Sample raw RAM data and actual prefetch write enable, destination egress, slot and written data. Check timing and routing against the live issue and compare bytes against capture-derived cell data. Observe absence of a write through bubbles and reset. |
| Egress and disposition | Actual stream valid/ready, full beat and metadata, bound descriptor and cell address on accepted output, cell-final and frame-final flags, scheduler acceptance feedback, and disposition valid and payload per ingress. |
| Abort and cleanup | Actual abort mark with descriptor and reserved count; cleanup grant, reclaimed address when present, and completion and released credit. |
| Resource returns | Actual cell and descriptor return enables and IDs at the pool boundary, including the pre-release association. Compare TX returns with accepted cell-final and frame-final beats and abort returns with accepted cleanup actions. Check merged credit deltas. |
| Control | Sample raw and local reset, initialization and RUN, AXI request/response handshakes and payloads, and observed live/snapshot values where applicable. |

Ingress and abort records use the physical ingress lane. Dispatch and
egress records use the physical egress lane. Cell and descriptor returns
use the physical egress lanes plus cleanup at index `N_TX`. Keep holes
in these arrays. The scalar write, publication, read issue, read capture and
cleanup each allow at most one event per edge. The admission result encoding
is 0 grant, 1 reject, 2 reserved and 3 reserved. Compare the full edge as a
batch so that permitted concurrent operations remain visible.

A frame-slot observation adapter may use actual hardware state and ownership
controls to normalize physical indices into logical roles. Preserve every
committed destination write and its data, including concurrent writes to
different destinations. Deriving writes or owner changes from expected
scheduler decisions is prohibited. The raw batch must retain evidence of
missing, duplicate and incorrect writes independently of the logical view.

## Enriched events and reset checks

Join raw facts to the capture and live-descriptor maps to add epoch,
sequence and tag for a DV event. Add route and other metadata from the
appropriate sampled record. Recover response address, frame and cell
position from the live issue at `t-L`. Record captured response only when
the actual due-slot write occurs. Report an old issue canceled by reset
from the pre-reset issue history. A physically scheduled arrival can be
identified by the RAM model or by issue timing, including across reset.
The raw RAM word has no response presence or epoch acceptance indication.
Check that a canceled arrival or bubble causes no actual write, credit or
TX effect. An unexpected write, absent due write or wrong destination is a
failure even if payload bytes happen to match.

| Component boundary | Modeled caller duties |
| --- | --- |
| Resource pools | Supply legal reservation commits, allocations, returns and cleanup inputs. The caller supplies any abstract owner context. Check the actual pool pins and counts. |
| Queues | Model the upstream publication producer and scheduler/TX slot consumer. Give publications known owned descriptors and capture associations. Drive eligible selections and check the actual append, old heads and binding. Queue-local retirement or reset inputs to the caller model govern reuse. |
| Memory and TX | Supply legal committed RX writes and scheduler bindings and ownership views as applicable. Model the fixed-latency RAM, stream sink and pool caller. An isolated TX caller may supply the link lookup. Observe TX's actual commands, reservations, prefetch writes, stream feedback and returns. |
| Admission, CSR and reset | Model absent traffic or pool callers at the component boundary. Supply local reset for isolated components. Test raw reset and its release on the production wrapper boundary. Use real stream and AXI handshakes where implemented. |

Component callers provide omitted actions as explicit test assumptions.
Integrated checking must establish those actions at their actual boundaries.
For composed storage, observe actual append and lookup addresses and data.
Check the TX and abort lookups independently when they coincide.

### Ingress observation

Use the [passive ingress adapter](ingress.md#passive-observation) to
distinguish the old candidate set, actual grants, requests, destination
writes and settled state. Check absences against independent eligibility
even on an otherwise empty edge. Require ready below two on active edges
and every eligible service. Check both allowed outcomes at full FIFO or
staging, including the guaranteed pop or accepted write for exchange.
Check order, occupancy and the held offer or head if exchange is declined.
Check prefix classification before staging space, discard bypass, held
headers with no batch effects and continued scanning of later ports.

Check both abort-prefix outcomes, including write cursor advance,
allocation, append when required, invalidation and resulting k. Check
independent write and cleanup rotation through gaps and idle RUN changes.
Require one cyclic grant on each active edge with old cleanup work. Apply both
[cleanup witnesses](ingress.md#cleanup-witnesses) and check deferral
against worst legal intervening contention at the decision edge. Check
the original deadlines, independent drain, physical returns, retained
ownership, exactly-once release and ordered status.

Qualify the checks for each legal alternative. An implementation can
consistently choose one, including immediate completion throughout.
Distinguish structural component preconditions from production coverage.
Claim composed reachability only with an observed trace or reached cover.

### TX presentation and arbitration

Check `MEM-08` from pre-edge read eligibility and actual read grants.
For `MEM-09`, derive per-egress eligibility from reset, initialization, RUN,
pre-edge logical ownership, accepted-beat order and buffered cell data.
Check due captures independently against live issues. Use the observed
capture for next-edge visibility. Ready and DUT presentation enables are
outside the eligibility predicate.

Assert `eligible |-> valid` on the same edge with arbitrary sink ready.
Compare the full offered beat and metadata on each eligible edge. Check
stable valid and record through stalls. Advance only on `valid && ready`.
An inserted bubble on an eligible edge fails even if the frame later drains.
Use separate sink-progress assumptions for eventual acceptance or drain.

Model buffered-cell visibility at the serializer boundary for the 65-byte
late-capture neighbors. In the full TX stage, if cell two has yet to issue
at the first accepted beat `a`, it has free credit and is eligible. With
functioning storage and RUN enabled, it captures by `a+N_TX-1+L` (at most
`a+5`). Cell one can retire no earlier than `a+7`.

## Stimulus, checking and coverage

Use SystemVerilog/UVM drivers and independent passive packet, control, memory
and edge-event monitors. Reconstruct accepted transactions from handshakes.
Check output bytes, metadata, disposition and ordering from independent frame
and resource ownership models. Check enriched batches against raw observations.
Retain the checked pre-edge state, accepted events and expected next state in
replayable evidence.

Behavioral scoreboards compare each observed transaction live. An atomic
architectural edge is one transaction. Derive pre-edge legality and compare
post-edge state before sampling functional coverage. The SV/UVM campaign
checks required bins, seeded detectors, reproducibility and exact drain. Keep
temporal assertions and formal properties at their respective boundaries.
C/C++ through DPI-C may supply expected values when the reference model is
demonstrably too complex for SV. The SV scoreboard owns the comparison and
verdict.

Python may generate stimulus, launch tools, propagate named tool outcomes
and render emitted results. Missing or failed execution and missing completion
are non-success. Python must never reconstruct observed state, compare DUT
transactions, qualify a fault from trace contents or decide functional coverage
acceptance. Apply the same boundary to behavioral checker qualification.

Run directed cases and seeded stimulus in both profiles, and both fixed read
latencies wherever the memory interface participates. Add targeted cases for
reachable coverage holes. The [implementation plan](../implementation/plan.md#directed-multi-egress-qualification-obligations)
lists important concurrency and threshold witnesses, expected outcomes and
detectors. Use positive neighbors and isolated intended negatives to qualify
detectors. Require observed mandatory bins, reproducible seeds and complete
frame and resource accounting after drain. Report code coverage, functional
coverage and proof results with their respective denominators and scope.

## Preparation and qualification

Follow the [role boundary](../../AGENTS.md#separate-rtl-and-independent-dv-ownership).
During preparation, derive and commit the model, directed witnesses and
coverage rules from the public inputs in a clean, allowlisted projection.
After freeze, bind the prepared checks and [formal properties](formal.md)
to production sources at a named revision. Report fixture replay, production
qualification and composition separately.
