# Public memory and TX preparation inputs

Use one pinned revision for the TM15 expectation freeze. Follow the
[repository role rules](../../AGENTS.md#separate-rtl-and-independent-dv-ownership).
Project only the normative material listed below. Exclude historical outcomes
and results links from the projection, including transitive reads.

| Public contract | Scope |
| --- | --- |
| `docs/spec/README.md` | Active authority table |
| `docs/spec/multi-egress-traffic-manager.md` | Profiles, framing, ownership, datapath and binding |
| `docs/spec/multi-egress-interfaces.md` | Profiles, packet ports and compact binding handoff |
| `docs/spec/payload-memory.md` | Untagged ports, read selection, links, credits, presentation and restart |
| `docs/spec/verification.md` | Raw edge sampling, caller duties and observer identity |
| `docs/spec/formal.md` | FP-TX row and Assumptions, covers and composition |
| `docs/spec/implementation.md` | Storage variants and composition boundary |
| `docs/spec/reset-timing.md` | Production release section, including the local reset caller |
| `verification/requirements.json` | Normative requirements. Trace read rotation to `MEM-08` and first-eligible-edge valid to `MEM-09`. |

| File | Allowed lines before freeze | Reviewed Git blob ID |
| --- | --- | --- |
| `docs/implementation/plan.md` | 19–20 and 24 (Memory and TX gate), 144–151 and 157–163 and 165 (directed obligations for credits, rotation, offers, binding, links, reset and full rate), 192–197 (Independent DV preparation) | `76da356160c31cc17c16afcaf22d3f761b27db25` |
| `rtl/include/multi_egress/tm_multi_fixed.sv` | 1–17, 25–28, 35–41, 65 (constants and types) | `4cee07b3c7d87b81e667ee4d79e61ebdaabde611` |
| `rtl/include/multi_egress/tm_multi_parameters.svh` | All (profile parameters) | `c4ab5a5fcdf9ea71a346f0d4b103a7d597dcac5a` |
| `rtl/include/multi_egress/tm_multi_types.svh` | 1–27, 29–41, 183–184 (geometry and egress type) | `13ebb8c819090ecc7d9d42577fe458e735ba080d` |
| `rtl/include/multi_egress/tm_multi_queue_types.svh` | All (queue records) | `f307ef2339eff496eb8008e47b8610d67a4b86de` |
| `rtl/include/multi_egress/tm_scheduler_types.svh` | All (remaining beat count) | `32255fdf5fb8398bc3092e574045919a1ed3be82` |
| `rtl/multi_egress/tm_queue_pkg.sv` | All (selection type) | `4f354839188c23a093e5763712f8b24425ff4102` |
| `rtl/multi_egress/tm_scheduler_pkg.sv` | All (scheduler port types) | `5854eba01f5b9bc62ec499ddce4910b51a8bcc34` |
| `rtl/multi_egress/tm_scheduler.sv` | 2–37 (parameters and ports) | `e97457e5a0c4d8a412068ae74cdb99eed1bdcaf7` |
| `rtl/multi_egress/tm_resource_pools.sv` | 2–39 (parameters and ports, with the geometry declarations above) | `edaa25e0d3b0ed036f52e44a12309f84728ea63d` |

Before exposing any listed file or range, compare `git rev-parse "$revision:$path"`
with the reviewed blob ID. Extract only the allowed lines from the verified
Git object. On a mismatch, withhold the file until the public-contract owner
revalidates its ranges and records the new blob ID.

Use the signal table in `docs/spec/payload-memory.md` for the RAM ABI. Keep
observed slots and IDs as correlation facts. Check legality and lifetime.

| Scope | Checks |
| --- | --- |
| TX with legal callers | Read selection, real RAM commands and due-slot writes, six-slot accounting, binding order, valid on the first eligible edge, TX bytes and metadata, stalls, feedback, returns and local reset. Supply legal owners and links, distinguish RAM bytes by address, and exercise both profiles and latencies. |
| Serializer with modeled cell visibility | Check the late-capture legal neighbors for `MEM-09`, including capture on the cell-retirement edge. |
| Memory/TX storage composition | Substitute each actual store for the RAM caller. Check commands and latency at the same ABI and check concurrent append, TX lookup and abort lookup against the actual link store. |
| Wider integration | Check actual RX writes, chain construction, publication, scheduler ownership transitions, cleanup traversal and pool credit merges. Run the balanced throughput gate and production raw reset release checks on the composition. |
