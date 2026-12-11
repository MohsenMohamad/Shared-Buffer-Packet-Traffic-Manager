# Public memory and TX preparation inputs

Use the adopted contract and declaration slices at one pinned revision.
Use the [repository role rules](../../AGENTS.md#separate-rtl-and-independent-dv-ownership)
for the allowed-source projection and expectation freeze.

| Public contract | Scope |
| --- | --- |
| `docs/spec/README.md` | Active authority index |
| `docs/spec/multi-egress-traffic-manager.md` | Profiles, framing, ownership, datapath and binding |
| `docs/spec/multi-egress-interfaces.md` | Profiles, packet ports and compact binding handoff |
| `docs/spec/payload-memory.md` | Untagged ports, read selection, links, credits, presentation and restart |
| `docs/spec/verification.md` | Raw edge sampling, caller duties and observer identity |
| `docs/spec/formal.md` | FP-TX safety, progress, assumptions and covers |
| `docs/spec/implementation.md` | Storage variants and composition boundary |
| `docs/spec/reset-timing.md` | Local reset caller and production release boundary |
| `verification/requirements.json` | Normative requirements |
| `docs/implementation/plan.md` | Directed qualification obligations for memory and TX |

| Public declaration | Allowed lines |
| --- | --- |
| `rtl/include/multi_egress/tm_multi_fixed.sv` | 1–17, 25–28, 35–41, 65 (constants and types) |
| `rtl/include/multi_egress/tm_multi_parameters.svh` | All (profile parameters) |
| `rtl/include/multi_egress/tm_multi_types.svh` | 1–27, 29–41, 183–184 (geometry and egress type) |
| `rtl/include/multi_egress/tm_multi_queue_types.svh` | All (queue records) |
| `rtl/include/multi_egress/tm_scheduler_types.svh` | All (remaining beat count) |
| `rtl/multi_egress/tm_queue_pkg.sv` | All (selection type) |
| `rtl/multi_egress/tm_scheduler_pkg.sv` | All (scheduler port types) |
| `rtl/multi_egress/tm_scheduler.sv` | 2–37 (parameters and ports) |
| `rtl/multi_egress/tm_resource_pools.sv` | 2–39 (parameters and ports, with the geometry declarations above) |

Use the signal table in `docs/spec/payload-memory.md` for the RAM ABI. Project
only the listed declaration slices. Keep observed physical slots and IDs as
correlation facts. Check their legality and lifetime without predicting allocation.

| Scope | Checks |
| --- | --- |
| TX with legal callers | Read selection, real RAM commands and due-slot writes, six-slot accounting, binding order, TX bytes and metadata, stall stability, feedback, returns and local reset. Supply legal owners and links, distinguish RAM bytes by address, and exercise both profiles and latencies. |
| Memory/TX storage composition | Substitute each actual store for the RAM caller. Check commands and latency at the same ABI and check concurrent append, TX lookup and abort lookup against the actual link store. |
| Wider integration | Check actual RX writes, chain construction, publication, scheduler ownership transitions, cleanup traversal and pool credit merges. Run the balanced throughput gate and production raw reset release checks on the composition. |
