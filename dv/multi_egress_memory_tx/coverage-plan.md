# Memory and TX coverage plan

Sample after the sealed edge compares. Count the required combinations in each
profile and latency. A seed count alone cannot pass a campaign.

| Cross | Required bins and exclusions |
| --- | --- |
| L × issue pattern × due action | For each L, all four (previous issue, current issue) patterns on active edges, with capture and bubble represented for each feasible delayed issue history. L=1 capture equals previous issue, so four of eight combinations are excluded. L=2 permits all eight. |
| Old credit × retire × contention | Zero, one and multiple free slots × local retirement yes/no × peer requester yes/no, for an egress with unread work. Exclude zero free with waiting unread in small: two owners × three cells maximum = six. For each L also require full with due+retirement and other-port issue, and one free with all three local events. |
| Final keep × stall × boundary | All eight low-contiguous keeps, with and without final hold, at single-cell and multicell endings, subject to minimum length. Single-cell 60–64 only gives keeps 0f,1f,3f,7f,ff. Include full intermediate cell final separately. |
| Presentation cause × ready | First visibility after capture, advance in same cell, buffered cell handoff and prebuffered promotion × ready high/low. Held offers separate. At the serializer boundary additionally require capture on, and after, the cell-final edge. |
| Owner role × promotion × response | Active/next response with or without simultaneous promotion, plus promotion without response. Active response on the edge that retires that same active frame is excluded: the accepted final cell was buffered pre-edge and an issued cell captures once. |
| Egress × class × return count | All physical lanes, all four classes, cardinality 1..N_TX of concurrently returning egresses. Observe a nonempty set with an interior hole in primary. Small's two lanes have no interior physical lane. Add the independent modeled cleanup lane. |
| Reset phase × reuse | All reset phases in the witness table × immediate ID/tag reuse with new bytes or fresh ID/tag. Inspect the stale bus without treating it as valid. |

Also require exact drain, replay, all configured geometry/latency pairs, endpoints,
fragmented chains, overlap of append and both lookups, RR masks and cursor wrap,
RUN idle transitions, early cell reuse, binding thresholds and both promotions.

Preparation uses seeds 17, 31, 53, 71, 97, 131, 193, 257 per configuration
for at least 4,096 RUN-active edges each. Replay seed 17 from clean control
and RAM state. Compare normalized stable edge streams in SV. Compare counts
and live allocations at drain. A clock-driven watchdog guards completion.

At the candidate stage use 20 seeds per configuration
(17, 31, 53, 71, 97, 131, 193, 257, 263, 269, 277, 281, 293, 307, 317,
331, 347, 359, 373, 389), 8,192 RUN-active edges per seed, and a composed
65,536-edge stress run with seed 401 per configuration. Check exact drain.

Qualify the named earliest detector with a legal neighbor and missing, wrong
and duplicate actions wherever representable. Targets include sealed edge
channels, arbitration/address/link, slot and capture, valid/beat/hold,
feedback and return lanes, reset and drain. Fault qualification and required
bins are checked in SV. See [witnesses](witnesses.md).
