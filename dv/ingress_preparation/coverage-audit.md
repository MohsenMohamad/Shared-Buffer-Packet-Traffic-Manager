# TM18 coverage audit and closure inputs

The original obligation identities are those in `5b2f27b718a7d75e8d2952ec99305dedfa5b645a`.
The original checked observations and missing IDs are preserved in
[artifact 17083995189](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49981101488/artifacts/17083995189).
The primary report started with 187 directed, 205 random-required and
538 combined misses. Small started with 159, 92 and 259. The complete
definitions deploy through SV and are independent of the observed set.

## Corrections and the first-edge witnesses

| Identity or predicate | Correction and reason | Legal neighbor |
| --- | --- | --- |
| RESET-PHASE/reuse/3 and /10 | [Ingress staging eligibility](../../docs/spec/ingress.md#service-and-space) counts a partial assembly as a slot. Subtract the partial slot per ingress, as derived from checked service bytes. Both predicates require at least one completed unwritten word. Existing identities stay reserved. | The partial-only edge 18 has old occupancy one and earns neither dependent stage credit. Completed-only edge 25 and completed plus partial edge 26 earn it. Each witness resets and writes changed useful bytes through the previous descriptor, address and tag on both profiles. |
| FMT-LIFETIME/drain_order/*/*/3 | [Abort traversal](../../docs/spec/ingress.md#abort-traversal) separates drain from cleanup. Reset-interrupted drain requires the prior checked settled drain bit. An already terminated drain with pending cleanup earns its own cancellation identity. | At edge 18, both old frames have checked pending cleanup. Serviced offending TLAST distinguishes terminated drain from a frame still waiting for a tail. |
| Small FMT-LIFETIME/material/0/1/1/0 and /1/1/1/0 | Excluded for the live product by the two-ingress write bound below. The cancellation and commit alternatives stay mandatory. | Legal old-written zero and one neighbors assert the same-frame grant at edges 26 and 34. Each commits or cancels on a separate clean run. |
| RESET-PHASE/reuse/8 and /11 | Use actual return on the immediately preceding checked active edge. Clear this history through inactive samples. Keep pre-reset publication independent of same-edge reset suppression. | The old publication and return snapshots are sampled before reset; retained raw traces are replayed under the tightened predicate. |
| ECN-CREDIT/cleanup_completion | Add a comparison of old H with the threshold for both a release-only cleanup completion and a joint physical reclaim and credit release. The original cleanup-kind bin covers both. Independently reconcile the actual settled H delta with reservations, TX retirements and completed cleanup credits. | Physical-only cleanup keeps H unchanged. It remains a separate pre-H class. |

RESET-PHASE/reuse/12–15 distinguish partial-only, completed-only,
both, and work outstanding on several ingresses. Existing IDs 0–11
retain their numerical identities. The first three new bins retain the
full descriptor/address/tag/useful-byte join.

### Small same-frame staged/partial bound

Let c be the close of the completed unwritten nonfinal cell of the
frame which subsequently aborts. Older frames consume the lane in
service order. On small, an older final at t can have at most one word
ahead at its close. The older head must leave by t+1 and its final by
t+3 under the cyclic writer. The current frame needs eight good
service edges to reach its first nonfinal close, so no older frame can
precede that word by c. Subsequent nonfinal words of this frame are
also at least eight service edges apart. Inductively there is no
older word ahead of the word closed at c.

The new word is visible at c+1 and must win by c+2. A good beat
opening its successor partial cannot service before c+1. The
malformed beat must then be serviced at c+2 or later to observe the
partial before the mark. If the completed word is still unwritten
in the pre-edge state, the mark is precisely at c+2 and its
same-frame write grant is mandatory. A different-ingress commit on
c+1 does not change that obligation. An earlier abort at c+1
cannot have the successor partial. The target may commit or cancel
its grant on the mark edge. This argument concerns reachable live
traffic and leaves the sealed capacity alternatives intact.

## Missing identities and lost hits

`coverage_closure_report.py original current` renders a JSON Lines
ledger from SV output directories. In each directory generate
`p0-required.jsonl` and `p1-required.jsonl` with the corresponding
SV binary's `+registry_only` mode. Copy each checked
`component-coverage.jsonl` to `p0-checked.jsonl` and
`p1-checked.jsonl`. Map the original report to the original
committed registry. The renderer keeps each profile/category/identity
separate, joins its generator and preconditions, and reports original,
added, excluded, final, observed, missing and lost counts. It does
not decide qualification.

Replaying the original archive revealed the following formerly credited
requirements which cannot remain under the corrected predicate.

- Primary combined `FMT-LIFETIME/drain_order/4/0/3` and small combined
  `FMT-LIFETIME/drain_order/4/1/3` used pending cleanup after the drain
  had already ended. The terminated-tail reset witness reproduces
  the false credit. The still-draining neighbor checks positive credit.
- Small independent random `RESET-PHASE/reuse/3` relied on a partial
  slot. The partial-only witness reproduces the old predicate while
  the two completed-stage neighbors distinguish the fixed semantics.

The largest groups in the original archive were admission prefix
(379 primary, 52 small), ECN credit (339 primary, 325 small), dynamic
policy (115 primary, 42 small), and framing/lifetime (67 primary,
65 small). Each number counts category obligations, with identities
allowed in multiple categories. Prioritize legal population and
rotation sequences, then the publication/credit timing deck and
the dynamic old-H/alpha construction.

Arithmetic admissibility is only a necessary bound until a legal
prehistory and actual trigger have been checked. Unclassified
remaining combinations stay registered. Neither missing hits nor
workload probability are reachability evidence.

## Supplemental inputs

| Sequence | Checked population and event timing |
| --- | --- |
| Admission | Rotate from the observed first decision after a legal bad-length rejection. Independently vary scan holes, same/different queues, first reason, and publication owner. Saturate old descriptors or cell credit through legal frames while preserving the other resource for the intended priority check. Hold an old owner for the decision-edge TX return. |
| Dynamic policy | Install the protected minima while stopped. Grow held credit through prior admitted and published owners. Select the positive shared remainder and a demand at the floor comparison, or exercise protected and insufficient cases. Sample same- and different-queue earlier grants on the actual target decision edge. |
| ECN credit | Check every original codepoint and enable state around old H below, equal to and above threshold. Align publication with a new same-queue grant, physical TX return, independent cleanup completion, and physical reclaim without release. |
| Abort lifetime | Check five framing phases, zero/one/two-cell prefixes, before/on/after cleanup drain termination, and reset with a missing TLAST. Interleave an independently published cell between the aborted owner's two physical writes before checking fragmented reclaim. |
| Asynchronous reset | Sample capture hold, concurrent captured work, unwritten completed assembly, and abort lifetimes before asserting reset. For pending-publication/return credit, one old owner must remain live while a different owner retires. Check the same physical address, descriptor and tag with changed useful bytes. |
| Write and return overlap | Establish one published owner per TX lane. Vary old final record, independent ingress write, physical cleanup and selected TX lanes. Each arm checks the actually sampled operations and complete drain. |
| Live status capacity | Align consecutive completed words on both small ingresses and let ready younger rejects build behind the slow oldest final record. Check old depths four and five, real ordered pops, and insertions. |

Directed supplemental UVM sequences use seed 17. Independent random
sequences use seeds 17 and 53, with a cold seed-17 replay. Eligibility
comes from the sampled SV gate after the independent oracle accepts the
trace. Reference-only build tests, fault injections and cold replay
copies never contribute a new hit. The 80 baseline identities and ten
cold replays retain their original seeds and budgets. Both mixed seed-17
spot checks and the primary live status witness matched the frozen
sample bytes in this checkpoint.

The compiler exceeded the local memory limit on the generated native
randomized reset replay. The directed native witness retained its exact
raw samples after the replay moved onto the existing UVM recorder and
checker. Both profiles pass the two randomized seeds and exact seed-17
replay with the retained-owner reset setup.

## Responder and detector qualification

The typed pool and link/RAM agents use independent active drivers and
passive monitors with separate UVM analysis ports. The qualification
fixtures compared 2,316 primary and 84 small pool observations and
15 link/RAM observations at each profile and latency. They checked
that a descriptor retired from a saturated pool becomes allocatable
on the next edge and covered concurrent return and reservation,
fragmented links, independently sampled lookups, RAM bubbles and reset. The standalone bindings
are qualified. Integration into the regular live component path remains
open. The [detector matrix](detector-matrix.md) records the first-edge
negative pairs and the remaining qualifications.

## Published checkpoint

The [machine-readable ledger](coverage-checkpoint.jsonl) contains every
remaining identity and the original, corrected, observed, missing and
lost counts by family and category. The numbers are from local SV replay
of the verified 256-case archive’s positive inputs and the qualified
supplemental cohorts. The primary snapshot precedes the complementary
primary-only rank, queue and cursor cases and the five additional
zero-minimum dynamic comparisons. Those cases are replayed separately
against the same SV registry.

All three observations forfeited by the initial sampling correction
were subsequently reacquired through legal witnesses.

| Profile | Directed missing | Independent random missing | Combined missing |
| --- | ---: | ---: | ---: |
| Primary | 3 of 296 | 15 of 350 | 39 of 1,017 |
| Small | 0 of 249 | 0 of 223 | 0 of 674 |

### Remaining checked dependencies

| Family | Profile | D | R | C |
| --- | --- | ---: | ---: | ---: |
| ADM-PREFIX | Primary | 3 | 15 | 35 |
| DYN-SHARED | Primary | 0 | 0 | 4 |

The admission sweep varies earlier grants, rejects and capture holes
while building old credit and descriptor populations through real grants.
It checks retirement on the decision edge. The remaining admission keys
need the specific scan positions, reservation prefix, reason, and return
mask to coincide under old-state resource precedence. A sampled return
cannot be consumed by admission as old-free supply on the same edge.

The dynamic sweep builds old H by publication, then exercises protected
minimum and widened comparison boundaries with real same-batch grants.
Any residual key in the ledger still requires its exact post-shared
credit, comparison and queue-prefix relationship in a single sample.

PREPARATION HOLD. The preserved 256-case hosted campaign remains the
last complete hosted run. Production remains NOT_RUN.
