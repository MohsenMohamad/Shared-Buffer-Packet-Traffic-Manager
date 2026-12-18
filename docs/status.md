# Integration status

| Area | Established evidence | Open work |
| --- | --- | --- |
| Resource pools | Independently qualified and merged | Integrated credit accounting |
| Queues | Independently qualified and merged | Integration with RX and TX |
| Scheduler | Independently qualified and merged | Integrated scheduling and throughput |
| Payload memory and TX | [#50 RTL and #51 merged-source qualification](results/multi-egress-memory-tx-qualification.md#merged-source-confirmation) include RAM substitution and both stores. At both latencies, ownership safety is unbounded for small arbitrary chains and bounded through depth 28 for primary contiguous chains. | Live RX writes, publication, cleanup traversal and integrated credit recovery |
| Ingress and admission | TM18 **PREPARATION PASS**. All 368 registered cases passed locally and on GitHub. [Execution record](../dv/ingress_preparation/execution.md) · [Accepted ingress contract and public boundary](implementation/ingress-boundary.md) | TM19 RTL and TM20 independent production qualification. Production remains `NOT_RUN`. |
| Integration | Public behavior and interface contracts are published. [Specification index](spec/README.md) | End-to-end datapath, reset release, throughput, and mapped timing |

The architecture freeze remains open under [Decision 0010](decisions/0010-multi-egress-queue-control.md).
