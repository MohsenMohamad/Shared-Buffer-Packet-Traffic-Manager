# TM19 ingress RTL handoff

Start a separate RTL task after maintainer resolution of A–C and the
independent TM18 expectation freeze. Pin current main and the approved
[ingress contract](../spec/ingress.md). Use the [packet and queue ABI](../spec/multi-egress-interfaces.md),
[behavior and workloads](../spec/multi-egress-traffic-manager.md),
[untagged memory](../spec/payload-memory.md) and [local reset](../spec/reset-timing.md#production-release).
The [architecture freeze](../decisions/0010-multi-egress-queue-control.md)
still requires integrated measurements.

Deliver registered capture, validation, rotating DROP admission, staging,
write and link commit, publication with ECN, ordered status, independent
drain and cleanup. Connect to the pooled boundary with validated idle
policy and local reset. Retain passive access to actual actions and settled
state. Use both profiles and latencies. Preserve same-edge reservation,
the edge after final write for publication and the balanced rate.

TM19 owns migration of `WAIT_PENDING` out of production admission and
the corresponding declaration fixture updates. Keep two-bit results 2
and 3 reserved and preserve all disposition values. Isolate compatibility
types for frozen consumers. Leave AXI ADMISSION bit 0 and ABI_VERSION 2
migration to the CSR owner along with control and counters. Raw reset
release belongs to wrapper integration.

Run `make doctor`, `make multi-egress-declarations`, designer lint and
registered designer smoke. Check actual service-to-ready, ordered
grant-to-owner, accepted write, publication/mark and cleanup paths with
declared endpoints. Report timing limits. Escalate changes to observable
edges or capacities before implementation.

Use the trusted candidate interface below once registered. Supply the
full RTL commit and consume only public status and bounded symptoms.
Keep independent verification sources, reports and vectors outside the
RTL task. Repair unmerged RTL on its own branch. TM20 owns independent
candidate and actual merged-source confirmation.

```sh
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl"
```
