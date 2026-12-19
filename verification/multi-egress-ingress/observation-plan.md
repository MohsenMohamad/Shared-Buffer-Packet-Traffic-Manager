# TM20 observation and execution contract

The merged TM18 [freeze](../../dv/ingress_preparation/freeze.md), [scope ruling](../../dv/ingress_preparation/scope-revision.md), [projection](../../dv/ingress_preparation/projection.json) and [coverage registry](../../dv/ingress_preparation/coverage-registry.md) govern the reference behavior. The [closure obligations](../../dv/ingress_preparation/closure-obligations.md), [detector matrix](../../dv/ingress_preparation/detector-matrix.md) and [proof plan](../../dv/ingress_preparation/qualification-plan.md) retain separate preparation and production denominators.

| Observer and reference | Required observations and comparisons |
| --- | --- |
| Source and ingress | External offers, ready and independent capture commit, old head, actual serviced record and settled depths. Compare presence on every edge. Use epoch, physical lane and capture sequence for frame lifetime. |
| Admission and owner mapping | Old U, H, descriptor supply, rank offers, dense decisions, reservation commits, grant IDs and physical owner destinations. Apply the frozen prefix and check settled effects after the full batch. |
| Assembly and physical storage | Old completed head, assembly/staging updates, write grant/accept/cancel, owner, position, final, committed write and actual RAM enable/address/data, append and both lookups. Assemble bytes from monitored ingress. Compare only defined tail bytes against the model and compare the complete committed word to the RAM port. |
| Publication and status | Good final write, final-record capture, publication, actual queue insertion, status insert/readiness destination/pop/pulse. Check publication exactly one edge after final write, pre-edge H for ECN, and no status bypass. |
| Abort and resources | Mark, committed prefix, cleanup rotation and traversal, each physical return lane, terminal credit/descriptor release and settled conservation. Check the deadline in simulation and prove it with arbitrary legal futures. |
| Queue and TX | Actual old-head pops, physical binding captures, read issue, route and due slot writes, settled frame/slot owners, output offers and per-lane acceptance/returns. Check payload from monitored captures, eligibility from independent buffered ownership, and exact final drain. |
| Reset | Immediate between-edge suppression and epoch cancellation, gated initialization and RUN, unchanged external store and later reused IDs with distinct data. |

## Campaign matrix

[campaigns.json](campaigns.json) defines 12 boundary/configuration pairs, 1,200 ordinary continuous runs and 60 cold replays. It also defines eight long contention runs and eight PERF-01 runs. Each ordinary case needs 8,192 checked RUN-active edges followed by complete drain. A latency of zero records a boundary without a RAM read port. Directed and supplemental campaigns retain the frozen witnesses for each applicable pair, with component-only alternatives reported separately.

Functional collection samples successful checked edges. Record directed, random, random-only and union independently. Keep native databases by production module, profile and latency. The mandatory obligations include exact point-level exclusions and reviewed closure. The formal plan requires production-bound FP-ALLOC, FP-DESC, FP-CREDIT, composed FP-TX, ingress control and all-futures FMT-06, with separate proof modes and non-vacuity covers.

## Packet observer reuse

The TM18 packet monitor samples the passive observation interface at a rising edge or asynchronous reset assertion. Its checker keeps capture sequence, admitted descriptor lifetime, per-queue FIFO order and bound egress ownership. The expected bytes come from accepted ingress offers. This reuse covers ordered packet delivery, metadata, hold and drain. Separate observers must qualify physical writes, actual queue and binding destinations, admission, old-free resources, cleanup and TX first-eligible timing. The TM18 [detector matrix](../../dv/ingress_preparation/detector-matrix.md) records the packet oracle's positive and negative qualification.

## Mutation trigger rules

| Hazard family | Contract-derived trigger and earliest comparison |
| --- | --- |
| Capture/service/order | An empty FIFO with a capture, an old eligible head, or full exchange. Compare actual ready, push/pop and order on that edge. |
| Admission/rank/credit | Reject followed by a grant, old scarcity with a return, or protected/shared threshold neighbor. Compare dense decisions, destinations, ranks, commits and settled credit on that edge. |
| Stage/write/link/publication | New close against old contenders, coincident abort/prefix or a successor write. Compare physical effects on the accepting edge and publication exactly one edge after final. |
| Status and cleanup | Younger completion behind older pending, reused descriptor, or multiple cleanup candidates. Compare destination writes and old-head pulse, actual grant/reclaim/release, and the cleanup bound at its deadline. |
| Reset and TX | Reset with outstanding ownership, or a fixed-latency read with held output and a distinct binding. Compare reset gating, actual due-slot target, first eligible offer and acceptance-qualified returns at their own edges. |

Freeze each concrete mutation and its clean control before running it. Independently report a termination that precedes the intended check as censored.
