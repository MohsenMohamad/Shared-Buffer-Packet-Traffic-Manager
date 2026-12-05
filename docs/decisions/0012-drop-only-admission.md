# 0012 DROP-only admission

A header gets one [admission decision](../spec/multi-egress-traffic-manager.md#admission-and-conservation)
when eligible for service. Reserve the whole frame or reject and drain it.
Keep structural backpressure, rotating prefix grants and next-edge visibility
of returned resources. Static and dynamic thresholds both apply.

WAIT could retain a resource-blocked head for a later grant. DROP removes the
retry state and its progress assumptions. A frame may drop during a temporary
shortage even if space returns on the next cycle. Priority flow control (PFC)
and headroom are possible future features outside this decision.

[CSR ABI version 2](../spec/multi-egress-interfaces.md#admission-discovery)
reserves ADMISSION bit 0. The [migration map](../implementation/multi-egress-contract-migration.md)
assigns decode and regression ownership and preserves replay of earlier results.
