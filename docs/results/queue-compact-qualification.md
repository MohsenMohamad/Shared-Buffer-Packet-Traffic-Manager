# Compact queue qualification

| Profile | Check | Result |
| --- | --- | --- |
| Primary 4×4 | Live UVM, 130 mandatory bins, three seeds, drain and exact replay | PASS |
| Small 2×2 | Live UVM, 50 mandatory bins, three seeds, drain and exact replay | PASS |
| Both | 20 checker negatives and their legal neighbors | PASS |
| Both | Three RTL mutations, original triggers and legal neighbors | PASS |
| Small 2×2 | Unbounded FP-QUEUE and FP-ORDER | PASS |
| Small 2×2 | Seven formal covers and independent eight-step BMC | PASS |
| Both | Full hosted workflow and source archive audit | PASS |

## Commands

```sh
make doctor
make multi-egress-queues-compact-preparation JOBS=2 RUN_ARGS='--profile primary --timeout 120 --build-timeout 1200'
make multi-egress-queues-compact-preparation JOBS=1 RUN_ARGS='--profile small --timeout 120 --build-timeout 1200'
tools/qualify_queues.sh "$FROZEN_PREPARATION_SHA" "$RTL_SHA"
```

Run preparation at the frozen revision with the validated toolchain.
The candidate command combines the named sources in a disposable worktree.
The observer captures actual offers and commits before the DUT updates.
It reads settled heads, counts and the active bitmap after the edge.

Seeds 17, 31 and 53 each reached 2,048 active edges and drained.
Seed 17 replayed 6,114 primary and 5,636 small sealed samples.
The checker rejected early binding with 17 old beats remaining. It accepted
binding with 16, and on the edge after the cell retirement.

## Open items

- Confirm qualification on the maintainer's exact merged RTL.
- Admission, capture, final write, TX slots and retirement use modeled callers.
  Integrated RAM, reset release and the production pool have separate gates.

## Faults and proofs

| Disposable fault | Legal trigger | Detector |
| --- | --- | --- |
| Empty bypass | Select the publication queue while it is empty | `BYPASS` |
| Stale refill | Pop a queue with an old successor | `WRONG_SUCCESSOR` |
| Lost dispatch lane | Select a valid old head on the highest physical lane | `DROPPED_HIGH_LANE` |

The small proof uses both egresses, eight queues and eight descriptors.
The reset base and four preservation checks cover queues, links, commits
and compact metadata. Capacity followed by drain and reuse reached step 127.
[Premises and composition](../../formal/multi_egress_queues/)

## Native code coverage

| Profile | Lines | Branches | Expressions | Toggle points |
| --- | --- | --- | --- | --- |
| Primary | 12/12 | 12/12 | 86/86 | 1,662/2,122 |
| Small | 12/12 | 12/12 | 60/60 | 1,205/1,552 |

[Compact preparation](queue-compact-preparation.md) ·
[Earlier candidate results](queue-qualification.md)
