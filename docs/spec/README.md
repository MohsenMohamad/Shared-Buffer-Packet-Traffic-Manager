# Specification index

The active design is the shared-buffer multi-egress traffic manager. The
behavior and interface contracts govern implementation. The
[implementation plan](../implementation/plan.md) defines acceptance and sequencing.

| Document | Authority |
| --- | --- |
| [Traffic manager](multi-egress-traffic-manager.md) | Profiles, framing, resource ownership, scheduling and performance |
| [Ingress](ingress.md) | Capture, admission, RX publication, cleanup and pool connections |
| [Interfaces](multi-egress-interfaces.md) | Packet and queue records, register map and CSR ABI |
| [Payload memory](payload-memory.md) | Read/write ABI, return routing and reset |
| [Verification](verification.md) | Observer identity, raw actions, independence and coverage |
| [Requirements](../../verification/requirements.json) | Requirement IDs and expected behavior |
| [Formal](formal.md) | Property families, assumptions, covers and proof scope |
| [Implementation](implementation.md) and [reset timing](reset-timing.md) | Lint, synthesis, constraints and evidence boundaries |
| [Toolchain](toolchain.md) and [automation](automation.md) | Open-source dependencies, commands and CI |
| [Triage](triage.md) and [references](references.md) | Failure diagnosis and supporting material |

For the retired design, see the [historical baseline](../results/README.md#historical-baseline).
