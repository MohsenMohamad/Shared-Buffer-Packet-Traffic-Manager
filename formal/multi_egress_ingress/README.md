# Production ingress formal checks

The runner builds the exact production datapath with real ingress, pools,
queues, scheduler and Memory/TX. It instantiates the harness without testbench
sources. The fixed symbolic descriptor covers every identity without limiting
other allocations, traffic or turnover.

The caller holds an unaccepted full ingress record, applies reset for two
sampled edges, changes RUN while idle, and stays within published policy
ranges. The harness permits arbitrary gaps, malformed frames, later resets,
sink stalls and RAM data. General ingress groups use packet RR without
shaping. The configured TX safety groups allow all three public scheduling
modes, arbitrary legal quanta and per-queue and per-port shaping. Configuration
can change while idle with RUN disabled. Safety proofs have no sink-progress
premise. The profile, latency, proof mode and depth appear in each manifest.

| Group | Scope |
| --- | --- |
| cleanup | Observed mark, cyclic grants, deadline from the watched frame's accepted write count, ordered reclaim and exact terminal credit, with turnover covers. |
| cleanup-rotation | Cursor, pending work, strict distance decrease, one-cell grant progress and immediate completion. |
| prefix | Dense decisions, full header validation, protected/shared arithmetic and exact prefix grants. |
| descriptor | A fixed symbolic descriptor through physical grant, RX, publication, binding, cleanup and final release. |
| ingress-descriptor-handoff | A symbolic status slot on each actual lane tracks its allocated descriptor until publication or cleanup. The proof keeps receiving, staged, pending-publication, cleanup and retired-status references distinct. |
| cleanup-mark | Physical prefix at mark, including a concurrent write, and the original reservation captured at grant. |
| receiving-physical-count | Counts physically accepted writes while the frame owns the receiving context. Checks that the written prefix plus the unwritten suffix matches the assembly position and that the abort context installs the count including a write on the mark edge. |
| stage-position-range | The remaining bytes and serviced word position stay within the legal original length. Every stage closure records a position within the configured frame-cell range. |
| tx-frame-ownership | A logical FIFO tracks the active frame and successor from actual dispatch. A terminal accepted beat advances that FIFO and generates exactly one physical descriptor-return pulse on its lane. The identity of the buffered cell remains part of the composed data-slot proof. |
| tx-slot-lifetime | Actual issues occupy the next old-free slot, each outstanding slot owns one due route and accepted cell boundaries retire the oldest buffered physical cell and descriptor. A separate composed claim checks that the retired descriptor identifies the active frame. |
| publication-shape | Committed cell counts agree with the admitted byte length. Live receive and staged owners preserve that relationship through the final write and registered publication. |
| credit | Old credit availability, merged per-queue and unreserved deltas, conservation and pressure covers. |
| credit-deltas | Merged reserve, release and physical free-count transitions at the stored count width. Range, ownership and conservation remain in the full credit checks. |
| pool-credit-transitions | The same transition checker on the production resource-pool instance with arbitrary encoded inputs after initial reset. Caller legality, range and ownership remain composed obligations. |
| allocate | Physical and descriptor free-set population, dense grants of distinct old-free ranks, and old allocated returns. |
| allocation-offers | Old-free allocation and distinct dense grants, independent of the return-ownership and population proofs. |
| pool-selection | Physical acceptance and unique offered ranks from the actual old-free bitmap. The separate composed proof connects the advertised count to that bitmap and validates returns. |
| descriptor-pool-population | On the actual descriptor pool, advertised free count equals bitmap population, and ranks name distinct old-free IDs with no return bypass. The caller must commit at most the old bitmap population and return distinct pre-edge owned IDs. The composed allocate and descriptor partitions own those preconditions. |
| cell-pool-population | On the actual cell pool, accepted writes select old-free IDs. Small directly checks bitmap population. Primary uses the symbolic bit transition and stored count delta with a disjoint-set induction. The caller must supply distinct pre-edge owned cell returns. The composed proof must discharge this premise. |
| tx | Actual issue and due routing, physical slot updates, earliest presentation, holds and acceptance-qualified returns. |
| tx-due-route | Actual RAM issue and fixed-latency due route, including the physical capture destination and sampled payload bus. Slot ownership and accepted retirement remain composed obligations. |
| tx-due-configured and tx-read-configured | The due-route and read-service safety checks with legal scheduler and shaping configuration exposed. |
| tx-configured-witness | Primary reachability search with public three-cell frames, full token buckets, pure or strict DRR, and optional reset after a read issue. Uses the same due-route and read-service cover predicates. Accepted ingress beats alone advance the source. |
| tx-return-acceptance and tx-output-presentation | Physical returns require an accepted egress transfer. An active owner with an available buffered head presents independent of readiness. Correct chain and oldest-slot ownership are separate obligations. |
| tx-held-final-witness | Detector qualification uses one legal 60-byte packet. The sink holds the first final offer and accepts its retry. Source and sink constraints are confined to this witness. |
| queue-singleton-order | Track the last publication and queue occupancy on sampled events. A same-queue append and singleton pop must dispatch the old descriptor. |
| control | Capture/stage bounds, no bypass service, empty stage pointer consistency and publication delay. |

These groups retain separate BMC, prove and cover outcomes. The prefix checks actual decisions. It does not establish mandatory service
for absent decisions. The TX group checks transport and presentation against
the bound packet record.

A pending lane remains RUN-active. On each intervening grant the cursor
gets strictly closer to that lane, so it is selected within N_RX edges.
The terminal grant completes immediately. The marked-prefix obligation
ties that cadence to the number of physical writes at the mark edge.
A pending abort retains drain or a first-beat boundary until completion.
That invariant excludes a second mark overwriting a pending reclaim. `cleanup-deadline` and `cleanup-release` start from the installed context. `cleanup-mark` checks that context against physical writes and the original reservation. `cleanup-physical-mark` isolates the count and first physical address using per-ingress write history, including a write on the mark edge.

`receiving-physical-count` ties the installed cleanup count and initial reclaim address to physically accepted writes through the mark edge. It proves that each append joins the previous accepted address to the current physical write. An older open chain must retain its next staged cell, and a chain owned by the active receiver has no older entries ahead of it.

`physical-link-memory` checks both production read ports against the last accepted append at an arbitrary address. Reads use the old successor before a same-edge append. The cell ownership proof still owes that the stored link belongs to the live frame being reclaimed.

## Staging repair partitions

`stage-pointers` isolates modulo occupancy. `stage-ring` checks disjoint removal and head preservation. `receive-suffix` reconstructs the receive owner from ring membership, status order and the distinct receiving, publication and reclaim contexts. It includes the partially filled slot in the capacity invariant and allows legal scheduler and shaping configurations. `drain-isolation` isolates the drain transition and `drain-witness` activates the public reproducer in bounded mode. `status-fifo` and `capture-fifo` check the ordered queues.

`stage-arrivals` checks the local bound of two service-driven cell closures per eight edges and covers consecutive closures. Staging capacity reachability also depends on the write grant cadence and disposal of aborted entries.
`stage-grant-cadence` verifies arbitration over actual old completed heads with a decreasing cursor distance. Physical acceptance and staged removal remain separate obligations.
