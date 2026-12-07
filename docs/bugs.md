# Open RTL defects

## Scheduler advances an already parked visit

In byte DRR, a low-credit current visit parks while a fitting peer binds.
After the peer retires, the lane can have an open slot and a single
remaining head belonging to the already parked class. The
[scheduling contract](spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping)
parks a temporarily blocked current visit once and preserves parked credit
until resume. With no eligible head and no new park, the cursor should hold.

The small profile takes two 192-byte class-0 publications, then a 60-byte
class-3 peer. Class 0 uses quantum 4,096, capacity 192 and refill 1 byte per
cycle. On directed edge 33 the only old head needs 192 bytes and has 26
tokens. Both implementations of the queue caller see no pop or bind. The
scheduler advances lane 0's cursor from 0 to 1, where the contract requires 0.
A class-2 peer leaves the cursor on class 3, and that legal neighbor passes.
Seed 17 first detects CURSOR at edge 152 in the small profile.

The scheduler encodes parked and current open visits in the same bitmap.
Its empty-opportunity transition rotates when the cursor points to that
open bit, including after a peer dispatch placed the cursor there.

Reproduce from the DV branch using the [qualification commands](results/multi-egress-scheduler-qualification.md#commands).
Run the neighbor, the focused bounded witness, and both production
campaigns on the repaired scheduler before closing the defect.
