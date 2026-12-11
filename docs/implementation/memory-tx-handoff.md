# Memory and TX handoff

Support both production profiles and read latencies 1 and 2. Use the
[untagged RAM ports](../spec/payload-memory.md) and
[compact scheduler and pool handoff](../spec/multi-egress-interfaces.md#scheduler-and-tx-handoff).

- Expose local reset, initialization, RUN, the complete committed binding,
  pre-edge active/next owners and remaining beats, and the stream and ready
  ports for each physical egress. Sample pre-edge values on the rising edge.
- Expose the actual read enable/address, selected descriptor and cell
  position, reserved egress/slot, nonfinal link lookup and raw RAM data.
  Sample the actual due-slot write enable, egress, slot and full word.
- Sample every actual TX acceptance, cell return and frame-final qualifier
  with cell address, queue and descriptor on its committing edge. Preserve
  physical lanes and holes. Cleanup is at lane `N_TX`.
- Observe actual write/append and abort lookup controls where composed.
  Expose settled ownership and remaining counts after the committing edge.

Run `make multi-egress-memory-tx-candidate` after the production binding
is registered.
