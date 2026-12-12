# Memory and TX preparation

| Scope | Gate |
| --- | --- |
| Directed | Frozen edge, serializer, fault, reset/reuse, transport and drain witnesses |
| Continuous | Mixed, saturated, single-egress, sparse and reset-focused, eight seeds at each profile/latency |
| Combined | Frozen mandatory crosses and a separate random-only union |
| Candidate | Production binding pending |

## Commands

```sh
make multi-egress-memory-tx-preparation
make multi-egress-memory-tx-candidate
```

## Open items

Production binding, storage composition and FP-TX proofs.

## Independence evidence

The earlier local light failure capture pins its source to the freeze commit.
The original scanner opens registered formal sources and their includes.
The transcript delivered the test identity and passing result to the
preparation owner. Its file-open list and the scanner's internal text are
unavailable in the retained evidence. The failure disposition and narrowed
rerun are recorded in [bugs.md](../../docs/bugs.md). The scan followed the
freeze and preceded the commit that added UVM. Git records identical frozen
model, coverage-plan and FP-TX blobs through that commit. Its witness diff
contains the small full-slot correction. The 16-beat pre-edge binding
window lets the 17-beat 129-byte owner accept one beat before a 192-byte
successor binds. Both owners still hold three cells at that point.
[Binding contract](../../docs/spec/multi-egress-traffic-manager.md#scheduling-lookahead-and-shaping)

[Original execution](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48874738767)
