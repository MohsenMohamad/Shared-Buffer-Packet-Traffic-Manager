# TM18 coverage refinement

This refinement follows freeze `6abf05aebdeaba6140496a92c2dae546dd1f9d08`.
It fixes the executed denominators below before the expanded campaign. The
full mandatory matrix starts in [freeze.md](freeze.md). The later
[scope revision](scope-revision.md) governs the composed storage workloads.
The [execution record](execution.md) reports closure of the final TM18
requirements.

| Configuration | Checked directed fixture denominator | Continuous execution denominator |
| --- | --- | --- |
| Primary, latency independent | Six rotation flags. Four immediate simultaneous releases, one isolated immediate release, one isolated deferral and its one release, and reset cancellation with distinct reuse bytes. | Five workloads × eight seeds and five cold seed-17 replays |
| Small, latency independent | Six rotation flags. One immediate release, one isolated deferral and its one release, and reset cancellation with distinct reuse bytes. | Five workloads × eight seeds and five cold seed-17 replays |
| Primary/small, storage L=1/2 | Required downstream witnesses in the approved plan. No credit from component caller retirement. | Storage-connected workloads required where applicable |

The six rotation flags are asynchronous reset sample, prefix reject/grant
hole, accepted old write with new assembly close, final write with append,
marked publication and final return. Reset counts and release multiplicity
are checked independently. Sample flags only after the oracle accepts the
whole edge. Fault runs never establish positive coverage.

All workload/profile/seed cells require at least 4,096 checked RUN-active
edges, a nonempty stimulus, admitted frames and complete status accounting
after final drain. Replay compares every raw edge, including empty active
and reset edges, in SV. Runtime execution counts and checked functional
bins represent different obligations.

## Cross requirements at this checkpoint

Admission and rotation require old/prefix resource distinctions. Oversized
or invalid routes do not require a QID bin. A rejected decision cannot
produce a reservation. Same-edge returns cannot satisfy that decision.
Dynamic bins must contribute a real minimum crossing and a shared-credit
comparison. Protected-only requests do not create an alpha rounding case.

The capture and staging crosses require separate observed exchange and
decline alternatives at capacity. Abort crosses must account for optional
write cancellation and bounded deferral as well as reclaim and drain
order. Publication and retirement crosses need assigned identity. A new
publication cannot retire its own data on the publication edge. Five
distinct returns require the primary profile. Small can return at most
three. The ECN cross uses old H under coincident credit changes. Reset
reuse requires the same address/descriptor/tag with independently checked
new bytes. Downstream crosses require actual issue, response, slot and
transfer samples at the applicable latency.

The subsequent [component registry](coverage-registry.md) enumerates the
reachable crosses and the [coverage audit](coverage-audit.md) records their
witnesses and exclusions. The directed fixture and continuous execution
denominators above are the historical checkpoint. Production binding,
production mutations and actual proofs are `NOT_RUN` in TM18.
