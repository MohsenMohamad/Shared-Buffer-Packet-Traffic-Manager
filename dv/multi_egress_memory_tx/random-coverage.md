# Continuous traffic coverage

The scoreboard samples after producer/RAM, ownership, read, stream and settled
comparisons. Random-only records carry workload and simulator seed. Directed
edge, serializer and fault results stay separately attributable. Merge hit
vectors in SV for each profile and latency.

| Hazard | Mandatory observed bins |
| --- | --- |
| Chain shape | Ascending neighbor, descending neighbor, fragmented link, physical maximum to zero, and interleaved writes while a predecessor chain is open. Completed multicell chains also classify as wholly ascending, wholly descending or fragmented |
| Cell reuse | 1, 2–8, and 9+ edges from actual release, plus reuse while the releasing descriptor remains live |
| Descriptor reuse | 1, 2–8, and 9+ edges from actual frame-final release to a new arrival |
| Concurrency | Staggered arrivals with other egress work live, simultaneous arrivals and bindings, and every active egress count from 1 to N_TX |
| Owner/slot pressure | Both one and two bound owners per physical lane, and observed slot occupancy from 1 to 6 |
| Reset | A pending issue canceled by reset followed by reuse of its descriptor, tag and cell with changed bytes |
| Workload outcomes | Mixed overlap, saturated six slots and concurrent returns, single-egress traffic on all lanes across seeds, sparse no-request gaps and idle RUN transitions, reset restart with changed bytes |

Both profiles support six-slot occupancy. In small, a three-cell active frame
of 129 bytes can bind a three-cell successor after one beat, before retiring
a cell. Small cannot have unread work behind six reserved slots because its
two owners hold at most six cells total. No third bound owner or seventh
slot is legal. Zero active egresses is included in the idle workload outcome.
Reset cancellations have separate accounting and do not enter retirement
distance bins. Use actual falling local reset and observed live issue routes.

Positive workload and seed records retain per-port arrivals, binds and handshakes,
length and stall distributions, cell/descriptor/response accounting, and
a random-object fingerprint. Seed 17 runs twice in separate simulator processes
per workload and geometry/latency, with exact normalized edge replay in SV.
Check distinct seed fingerprints in SV before accepting the union of mandatory
bins. The original [production campaign](coverage-plan.md) remains the base tier.
