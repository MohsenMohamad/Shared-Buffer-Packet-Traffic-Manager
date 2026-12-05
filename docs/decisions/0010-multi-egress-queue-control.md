# 0010: Multi-egress queue/control feasibility

**Keep the dependent RTL freeze gate open.** Finite queue metadata, old-state
admission and independent link service can reproduce all eight primary balanced
traffic windows in the edge model. The serial primary admission prefix misses
10 ns. A separately mapped lookahead prefix preserves reservation and return
visibility. It reduces the setup deficit and still misses the target. The
[measured results](../results/TM04-queue-control.md) give the exact outcomes.

Carry forward same-edge cached-head refill as the primary queue candidate.
It lowers the number of concurrent descriptor lookups, preserves next-edge
publication visibility and retains one binding opportunity per egress per
edge. The mapped primary cache and cell-control cones need load repair
and matched timing checks. Keep dedicated TX and abort link service and
the 1R1W 512-bit payload interface. The registered request experiment adds one edge after ownership
binds. Its late first-cell handoffs make it a weaker default at the published
buffer depths.

Before freezing the architecture, measure the selected same-edge admission
architecture against the [DROP-only contract](../spec/multi-egress-traffic-manager.md#admission-and-conservation). Re-measure the static and dynamic
consumers, including early availability, four grants, all return lanes and
next-edge policy feedback. A staged alternative also needs exact-latency
replay with the current pools, including the small mixed workload and the
supplemental primary handoffs. Time composed scheduler, token, receive and
TX/cleanup paths and characterize the reset release source and distribution.

## Timing follow-up

Carry the balanced, same-edge prefix and cached heads into the next
composition review. The [follow-up](../results/TM04-control-timing.md)
meets the reference 10 ns data target in the isolated primary admission
fixture with both modes enabled. The balanced reductions preserve grant,
reservation, service and return visibility. A serialized two-edge admission
batch improves setup, but loses balanced throughput with the published
capture and staging depths. Retain it as a diagnostic.

The admission measurements in this follow-up use the original DROP/WAIT
fixtures. Keep their scope and recorded revisions. Carry the balanced
same-edge control forward for integrated timing. Compare measured reset
release with the required window and check scheduler and datapath composition.

## Composed control disposition

Carry balanced same-edge admission and same-edge cached heads into the next
integration measurement. The [composed study](../results/TM04-composed-timing.md)
clears the known capacitance violations and the newly measured short control
paths with mapped buffers. The buffers preserve all logical connections and
ownership edges. Both latency settings pass the balanced traffic model gate.

Keep the RTL freeze gate open. The [production reset boundary](../spec/reset-timing.md#production-release)
assigns release to the TM top or in-tree wrapper. Reset integration must
characterize its launch, slew and distribution at actual capture and write
endpoints. The connected
primary reference requires 0.34368–6.88617 ns at its ideal reset root and
leaves 0.73 ps of data hold margin. Before freezing, remeasure with the
remaining ingress, payload and CSR paths live and a specified fanout limit.
Independent qualification remains a separate phase.

Use the [compact queue records](../spec/multi-egress-interfaces.md#queue-and-binding-records)
and [untagged payload interface](../spec/payload-memory.md) for new integration.
The [migration map](../implementation/multi-egress-contract-migration.md)
records the remaining declaration and qualification work.
