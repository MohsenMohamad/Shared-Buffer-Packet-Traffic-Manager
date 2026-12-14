# Shared-Buffer Packet Traffic Manager

A single-clock SystemVerilog traffic manager for variable-length Ethernet
frames. The primary architecture connects four 64-bit inputs to four independent
64-bit outputs. Sixteen output queues share 1,024 payload cells and 256
descriptors. The design reserves an entire frame before service, publishes it
after the final validated write, and schedules four traffic classes per egress.

| Profile | Ports | Queues | Cells / descriptors | Frame bytes |
| --- | --- | --- | --- | --- |
| Primary | 4×4 | 16 | 1,024 / 256 | 60–1,536 |
| Small | 2×2 | 8 | 16 / 8 | 60–192 |

Both profiles use 64-byte cells, one shared read and one shared write per
cycle, and fixed read latency of one or two cycles. The contract defines
DROP admission with static or dynamic thresholds, byte DRR, packet round robin,
strict priority, token-bucket shaping, ECN metadata and AXI4-Lite control.
[Behavior](docs/spec/multi-egress-traffic-manager.md) · [Interfaces](docs/spec/multi-egress-interfaces.md)

## Status

Pools, compact queues, scheduling and untagged Memory/TX have merged with
component qualification. Ingress integration, production reset release,
CSR ABI 2 and end-to-end acceptance remain open. [Current evidence and gates](docs/status.md)

## Run the available checks

Use the pinned Linux x86-64 toolchain from the [setup guide](docs/implementation/toolchain.md).

```sh
make setup
make doctor
make multi-egress-declarations
make multi-egress-pools-preparation
make formal-symbols
```

See [verification](docs/spec/verification.md) and [results](docs/results/README.md)
for the declaration fixture, independent pool replay and formal frontend scopes.
