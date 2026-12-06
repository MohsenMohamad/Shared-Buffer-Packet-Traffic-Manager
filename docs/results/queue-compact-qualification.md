# Compact queue qualification

| Profile | Check | Result |
| --- | --- | --- |
| Primary 4×4 | Live UVM, 130 mandatory bins, three seeds, drain and exact replay | PASS |
| Small 2×2 | Live UVM, 50 mandatory bins, three seeds, drain and exact replay | PASS |
| Both | 20 checker negatives and their legal neighbors | PASS |
| Both | Empty bypass, stale refill and lost dispatch lane mutations and legal neighbors | PASS |
| Small 2×2 | Unbounded FP-QUEUE and FP-ORDER, seven covers, separate eight-step BMC | PASS |
| Both | Frozen TM08 and compact preparation replays | PASS |
| Both | Full hosted qualification on merged RTL and audit of 94 archived case manifests | PASS |

## Commands

```sh
make doctor
make multi-egress-queues-compact-preparation JOBS=2 RUN_ARGS='--profile primary --timeout 120 --build-timeout 1200'
make multi-egress-queues-compact-preparation JOBS=1 RUN_ARGS='--profile small --timeout 120 --build-timeout 1200'
tools/qualify_queues.sh "$FROZEN_PREPARATION_SHA" "$RTL_SHA"
```

The merge preserves the candidate production RTL, transitive headers,
contract and geometry. Queue source registrations, tool locks, build and proof
settings and passive sampling match the pre-merge execution.
The observer samples publication, binding and dispatch at the active edge
and reads settled heads, depth and active state after the edge.

Seeds 17, 31 and 53 each ran 2,048 active edges and drained. Seed 17 replayed
6,114 primary and 5,636 small sealed samples. Binding with 17 old beats
remaining was rejected. Binding at 16 and after cell retirement passed.
The original mutation triggers and legal neighbors passed. Each injected
fault reached its named detector (`BYPASS`, `WRONG_SUCCESSOR`, `DROPPED_HIGH_LANE`).

The small proof covers two egresses, eight queues and eight descriptors
under legal publication and selection with arbitrary stalls and sampled
local reset. The reset base and four preservation checks cover queue views,
links, commits and all 45 compact metadata bits. Capacity, drain and
descriptor reuse reached step 127. [Premises](../../formal/multi_egress_queues/)

## Native code coverage

| Profile | Lines | Branches | Expressions | Toggle points |
| --- | --- | --- | --- | --- |
| Primary | 12/12 | 12/12 | 86/86 | 1,944/2,122 |
| Small | 12/12 | 12/12 | 60/60 | 1,389/1,552 |

Directed stimulus fills and drains every queue at descriptor capacity.
Each lane binds and refills through a max-length frame at the highest cell
address and uses all-ones and all-zero tags.

| Untoggled signal bits | Primary | Small | Reason |
| --- | --- | --- | --- |
| `publication.metadata`, `published.metadata`, cache `publication_metadata` and `refill_metadata[*]`, and small `binding[*].metadata` — `length` | [15:11] | [15:8] | Declared frame maximum is 1,536/192 bytes. |
| Same metadata copies — `cells` | [10:5] | [4:2] | A legal frame uses at most 24/3 cells. |
| `selected_qid[*]`, `dispatched[*].qid` and small `binding[*].qid` | [3:2] | [2] | Each instance encodes its fixed egress. Only class varies on a lane. |

The archive audit records each zero transition by signal, bit, direction
and hierarchy. Toggle totals include directional points.

## Open items

- Both R01 maps miss hold (−0.00935 ns). Capacitance slack is −0.09755 fF
  primary and −4.42241 fF small. Setup slack is +6.19842/+6.66973 ns.
- Reference reset recovery/removal is +7.94904/−0.14368 ns in both profiles.
  Composed timing and physical reset release remain open.
  [R01 measurements](compact-queue-candidate.md) · [Decision 0010](../decisions/0010-multi-egress-queue-control.md)
- Admission, capture, final write, TX slots and retirement use modeled callers.
  Integrated RAM, reset release and the production pool have separate gates.

[Compact preparation](queue-compact-preparation.md) ·
[Earlier candidate results](queue-qualification.md)
