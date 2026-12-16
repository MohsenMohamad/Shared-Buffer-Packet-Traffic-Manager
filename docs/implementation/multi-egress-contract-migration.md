# Multi-egress contract migration

The [specifications](../spec/README.md) and
[requirements registry](../../verification/requirements.json) govern new
implementation on merge. Current declarations and fixtures remain at their
existing ABIs until the assigned stages migrate them.

| Boundary | Current declarations or fixtures | Implementation owner and exit check |
| --- | --- | --- |
| Queue production | `tm_multi_queue_types.svh` defines compact publication, head, binding and dispatch. The tagged-memory and historical observation fixtures use the enriched records in `tm_multi_types.svh`. | [#40](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/40) covers compact queue storage and both-profile declaration checks. |
| Queue verification | `dv/multi_egress_queues/queue_types.sv`, the queue bench and the queue [preparation](../../verification/sources/multi-egress-queues-preparation.json) and [candidate](../../verification/sources/multi-egress-queues-candidate.json) source sets. | [#41](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/41) owns the queue observer, modeled callers, production bind, replay and formal adaptation. Qualify compact records and reconstruct identity in DV. |
| Memory and TX | `tm_multi_types.svh` carries tagged memory and enriched observation records. `tm_multi_ports.sv` and `tm_multi_ports.svh` expose those fixture ports. The production scheduler exposes compact bindings and acceptance feedback. | Memory/TX owns the untagged controller ports, both storage variants, the link store and lookup ports, outstanding routes, six data slots and serialization. The scheduler owns frame slots and remaining beats. RX supplies committed chain updates and cleanup owns abort traversal and reclamation. See the [public preparation inputs](memory-tx-boundary.md). |
| Reset | `tm_multi_ports.svh` exposes component `rst_n` and `epoch_id`. The composed timing fixture uses reference reset assumptions. | Reset integration owns the production top or in-tree wrapper, release timing and integration verification. If retained, route `epoch_id` only at the observation boundary from the verification coordinator. Preserve the isolated local-reset interface. |
| Admission | `tm_multi_fixed.sv` names `WAIT_PENDING`. `tm_multi_types.svh` carries the ordered admission lane. The pool commit interface already accepts committed grants. | TM19 owns the production DROP-only declaration and migration of `WAIT_PENDING`. Reserve admission results 2 and 3. Keep disposition codes separate. See the [ingress handoff](ingress-handoff.md). Admission DV owns the [directed DROP coverage](plan.md#drop-and-csr-regression-ownership). |
| CSR | `tm_multi_csr.sv` publishes ABI version 1 and `ADMISSION_WAIT`. `tests/multi_egress/tm_multi_csr_test.sv` checks those declarations. | The later CSR owner migrates the AXI declarations, ABI version 2, reserved bit 0 and register decode. CSR DV owns discovery, byte strobes and whole-write rejection tests. |

The declarations live in [rtl/include/multi_egress](../../rtl/include/multi_egress).
The shared [declaration source set](../../verification/sources/multi-egress-declarations.json)
contains `tests/multi_egress/tm_multi_batch_test.svh`, `tm_multi_layout.sv`,
`tm_multi_pair.sv` and the CSR fixture. Each owner updates its section of
those fixtures and of `tools/multi_egress_declarations.py` with its boundary
change. New observation producers expose the [raw actions](../spec/verification.md#raw-edge-observations)
at their own commit points. Integrated DV joins them into one sampled edge.

## Scoped compatibility

| Existing consumer | Migration path |
| --- | --- |
| Declaration fixture | Keep the current layout and CSR sentinels for compatibility sources until their owning stages land. Old `frame_id_t`, `owner_t` and `edge_batch_t` encodings serve those fixtures. Remove the production dependency on the enriched encodings as each boundary migrates. |
| Queue preparation on main | Keep the modeled caller runnable against its current fixture until queue DV updates the adapter. Bind the live queue proof and qualification to the compact boundary. |
| Scheduler | Preserve compact binding records, frame-slot state and accepted-beat feedback. Compose via the published ports. Keep enriched identity at the observation boundary. |
| Pool RTL and frozen pool CI | `rtl/multi_egress` pool modules share geometry types from `tm_multi_types.svh`. Preserve those types and the committed-grant/return contract. Keep the tagged [pool preparation](../../verification/sources/multi-egress-pools-preparation.json), [pool candidate](../../verification/sources/multi-egress-pools-candidate.json) and `dv/multi_egress_pools/abi.py` working through scoped fixture types or a DV-only adapter. Preserve `make multi-egress-pools-preparation` on both profiles in CI during migration. Replay frozen results from their recorded revisions. |
| Tagged request/response fixture | The old `cell_read` and `cell_response` pack tags and addresses, and `read_response.identity.valid` and `accepted_epoch` distinguish presented and accepted responses. In new DV, use the sampled RAM command, issue history and actual prefetch write. Reconstruct canceled arrivals from issue timing. Compatibility encoding belongs in the fixture or DV adapter. |
| WAIT-era admission fixture | Keep its original code 2 only for replay of its original ABI. New observation reserves code 2 and keeps grant 0 and reject 1. Reproduce earlier WAIT traffic/control model runs under their original contract. |

The [declaration qualification](../results/TM03-multi-egress-declarations.md),
[frozen pool preparation](../results/TM05-pool-dv-preparation.md),
[pool qualification](../results/TM07-pool-qualification.md),
[traffic model](../results/multi-egress-datapath-feasibility.md) and
[control](../results/TM04-control-timing.md) and
[composed timing](../results/TM04-composed-timing.md) reports retain their
original source and result identities. Use those revisions for historical
claims and rerun the affected checks on each implemented boundary for the
new contract.
