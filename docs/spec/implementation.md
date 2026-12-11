# Implementation analysis

Use the public library recorded in the run manifest. Use an identified public reference library such as Nangate45 typical. Record source, digest, units and PVT; report results within that analysis boundary.

The production implementation experiment MUST state whether area includes payload storage, metadata, FIFOs, control and observation logic. For the small I0/I1 profiles, prefer a fully mapped payload memory so the boundary is unambiguous. For a large abstract-SRAM profile, separate logic/metadata metrics from storage bits and assumed memory latency.

Run explicit SDC setup: clock period, uncertainty, min/max input delays and slews, min/max output delays and loads. Review setup/max and hold/min paths, unconstrained endpoints and timing exceptions. Do not cut valid paths merely to make slack positive. Initial 10-ns/100-MHz conditions are a working reference point, not a guaranteed final Fmax. A typical-corner ideal-clock hold result is not post-CTS or multi-corner closure. PPA power claims are excluded unless an actual power-estimation flow and activity assumptions are added.

At least one meaningful architectural comparison must connect a diagnosed cause to a measured result: e.g. a flat versus banked/register-pipelined memory, an allocator selection structure, queue-head lookup pipeline or an active-queue scheduler optimization. Report added registers/storage, latency and throughput as well as area/slack. A result that worsens one metric can still be a valid engineering finding.

Compare both storage variants at equal payload capacity within each profile.

| Variant | Read structure | `MEM_RD_LATENCY` |
| --- | --- | ---: |
| Flat | One read stage | 1 |
| Banked | Two read stages with registers and physically independent banks read in parallel | 2 |

Expose the [untagged payload ports](payload-memory.md) on the controller for
RAM substitution. Compose those same ports with each synthesizable store.
Both variants accept one read and one distinct-address write per edge.
Use the same six prefetch slots per egress, including outstanding reads, at
each latency. Each controller receives local reset. The production top or
wrapper owns [raw reset release](reset-timing.md#production-release).

Verilator RTL lint is required. Do not blanket-disable warning classes to close lint. Scope a waiver to the exact construct and document its functional reason. Keep simulation-only classes and monitors out of synthesis source lists. Use synthesizable SystemVerilog accepted by the registered pinned `read_slang` flow. Qualify constructs beyond that tested subset before relying on them.

Use the shared [reset timing convention](reset-timing.md). [R01](../implementation/tasks/R01-reset-timing.md) owns its executable recipe for allocator and integrated timing measurements. Separate data setup/hold from reset recovery/removal and fanout; retain conditional or unresolved reset closure when the external release envelope is not established. Preserve original study constraints/results rather than relabeling them after a scenario change.

Follow the [durable evidence policy](../documentation.md#durable-evidence-for-new-work) for generated netlists, timing scripts, logs, waves and measured results. Report positive setup slack within the measured reference corner and constraints.
