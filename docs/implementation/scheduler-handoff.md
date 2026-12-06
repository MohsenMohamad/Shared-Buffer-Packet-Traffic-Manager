# Scheduler RTL handoff

Implement the [scheduler behavior](../spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping)
and [public queue and binding records](../spec/multi-egress-interfaces.md#queue-and-binding-records)
at the standalone [local reset and RUN boundary](../spec/reset-timing.md#production-release).
The primary and small profiles each have four classes per egress.
Use a distinct RTL branch and send the exact candidate commit to independent DV.

At the boundary, provide the scalar actual append with complete metadata, the
old queue head view, the physical egress pop and binding lanes, and the actual
writes, destination indices and captured records for every physical frame
slot. Preserve presence and multiplicity. Provide accepted beat, frame-final
and ownership controls, plus settled queue heads, depth, active map, logical
visit/cursor/deficit state, enabled balances and active/next owners. The
observer may normalize slots from actual hardware controls and state. Its
observations must retain missing, duplicate and incorrect writes.

`make multi-egress-scheduler-preparation` runs the scheduler boundary suite.
`make multi-egress-scheduler-candidate` returns NOT_RUN pending production
binding. Independent DV will combine the exact RTL and DV revisions, register
production sources separately, and run the candidate gate, coverage and
FP-SCHED from that combined tree.

On concurrent acceptance of the only active owner's final beat and legal
successor binding, retire the old owner and capture the complete successor
once. The successor settles as active with the next slot empty. Either direct
physical replacement or slot rotation is legal. The first permitted emit
edge is the following edge, subject to payload readiness.

Reset initializes each cursor to zero. Preserve each cursor independently
through idle RUN disable, legal reconfiguration including mode changes, and
RUN enable. Apply the published empty-queue rules and RUN bucket initialization.
