# Queue formal preparation

`queue_properties.sv` specifies FP-QUEUE and FP-ORDER for the small
2×2 profile with eight qids and eight descriptors. The independent lists
check every old head and accepted physical-lane dispatch, then the merged
depth, active bit, head metadata and tail descriptor at each qid. Arbitrary
operation duration is the target for both safety families. All arbitrary
caller actions are explicit input ports under the selected Slang flow.

The future production binding supplies raw candidate views and events, plus
the independently validated caller controls. Reset starts asserted and is held
for two rising edges at each episode. The supplied epoch is stable while
running. Only one already validated publication is available per edge.
A publication descriptor must be in RX at the start of the edge with a
matching full owner and reservation. A new grant requires a pre-edge-free ID
and sufficient pre-edge credit. A TX return or cleanup requires an old owner
in the applicable state. One grant per edge is sufficient to reach every
queue-update witness and leaves the multi-grant pool proof to FP-DESC. No
scheduler policy, ready progress, fairness, memory response timing or
implementation-provided owner counters constrain queue safety. Frame payload
and physical cell addresses are outside the proof. The ghost tracks credits
only to make the caller's ownership transitions legible and legal.

Covers target empty publication with a selection attempt, two simultaneously
active qids, singleton exchange, multi-entry exchange, both lanes with
publication, highest lane alone with publication, all IDs queued, near-full
exchange, retirement followed by reuse and reset with outstanding work.
Their legal setup is constructive. Start with old-free IDs, reserve then
publish on later edges, and populate the required qids before choosing the
concurrent selections. Near-full uses seven queued IDs and one separately
owned RX ID. Retirement or cleanup frees an ID for a later edge. A reset
may interrupt any populated state. No cover needs a full-queue publication,
same-edge return reuse or an empty-head dispatch.

Production elaboration, cover reachability execution, unbounded proof and
formal mutations are pending the candidate binding and are NOT_RUN.
