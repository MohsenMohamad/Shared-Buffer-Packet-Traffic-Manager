# Scheduler RTL handoff

Implement the [scheduler behavior](../spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping)
and [public queue and binding records](../spec/multi-egress-interfaces.md#queue-and-binding-records)
at the standalone [local reset and RUN boundary](../spec/reset-timing.md#production-release).
The primary and small profiles each have four classes per egress.
Use a distinct RTL branch and send the exact candidate commit to independent DV.

At the boundary, provide the scalar actual append with complete metadata, the
old queue head view, the physical egress pop and binding lanes, and the actual
slot capture records. Preserve presence for each lane. Provide accepted beat,
frame-final and promotion actions and settled queue heads, depth, active map,
logical visit/cursor/deficit state, enabled bucket balances and active/next
slot ownership. Expose actual action controls or signals that an observation
adapter can sample, including reset suppression. A logical active/next role
can be identified independently of physical storage index.

`make multi-egress-scheduler-preparation` runs the scheduler boundary suite.
`make multi-egress-scheduler-candidate` returns NOT_RUN pending production
binding. Independent DV will combine the exact RTL and DV revisions, register
production sources separately, and run the candidate gate, coverage and
FP-SCHED from that combined tree.

Request a contract ruling on the physical capture target when an active final
and new successor binding coincide if the target is externally observable.
Request a ruling on cursor retention if changing scheduling mode during
RUN-low idle is intended to move a nonzero cursor. Future integrated work
qualifies payload readiness and reset release at the production boundaries.
