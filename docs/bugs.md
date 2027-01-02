# RTL defects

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
That extra advance can serve class 1 first when both heads become eligible.
A class-2 peer leaves the cursor on class 3, and that legal neighbor passes.
Seed 17 first detects CURSOR at edge 152 in the small profile.

The original scheduler treated any open bit at the cursor as a current visit.
The repair records `current_valid` through the cursor and emits `new_park`
only for a blocked current visit. A peer visit can determine the cursor
and become current on the parking edge.

Independent retests on both profiles held cursor 0 through repeated blocked
opportunities, then bound classes 0 and 1 in that order. The class-2 neighbor
held cursor 3 and bound classes 0 and 1. The blocked credit was 26 tokens
in small and 194 in primary. Both witnesses passed with modeled queues and
production `tm_queues`. The focused 36-step BMC passed on the repaired RTL.
The original observation adapter and failing proofs retain their own identities.

The cursor witness and its class-2 neighbor passed again on merged main in
both production stages and profiles. The focused 36-step BMC passed on the
merged source. [Merged-source CI](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/48588834640)

Reproduce from the DV branch using the [qualification commands](results/multi-egress-scheduler-qualification.md#commands).

## Memory and TX preparation findings

| Date | Block | Disposition | Detecting check | Root cause | Fix |
| --- | --- | --- | --- | --- | --- |
| 2026-12-11 | Small full-slot witness | verification-defect | Binding threshold and cell-retirement arithmetic | A 192-byte frame retires a cell before its successor becomes eligible to bind | Use a 129-byte active frame and a 192-byte successor. Preserve the original in the freeze commit. |
| 2026-12-11 | Scoped light check | verification-defect | Failure-capture unit tests | The local file-list selector also filtered disposable repositories. The all-registered-formal audit scanned implementation text after freeze and reported only its verdict. | Limit the selector to the preparation worktree and omit the all-source audit from the local projection. The scoped rerun passed 75 tests. |
| 2026-12-11 | Return-lane coverage stimulus | verification-defect | Pinned Verilator width check | The directed sparse-lane case assigned a four-bit value to the integer lane mask | Use an integer-width literal and rerun all profiles and latencies. |
| 2026-12-12 | Continuous traffic randomization | verification-defect | Pinned Verilator width check | The randomization result is an integer and the check takes a bit | Compare results explicitly to one or zero. The native capability probe and directed smoke passed. |

## Memory and TX qualification findings

The small L=1 composed directed case stopped at edge 2099 with `BINDING`
against candidate `582ba3c` and DV `59a783d`. The idle-rotation witness
requested RUN and wrote descriptor 0's cell 0 on the same edge. The write
was gated while RUN was committing, leaving a later publication without a
stored cell. Descriptor 2's write on a subsequent RUN-active edge
committed. The composed stimulus now leaves the RUN transition edge empty.
[RUN control](spec/multi-egress-interfaces.md#global-words)

The composed small L=1 directed run at DV `4db9539` reached drain and
reset/reuse coverage, then failed `MISSING_TRIGGER_BAD_WINNER` and
`MISSING_IDLE_CURSOR`. Scalar publication staggered the two empty-lane
bindings. The corrected stimulus queues successors behind two 17-beat
owners and opens both binding windows on one accepted-beat edge. The small
L=1 directed run passed at DV `4fa2b5f` with all 28 event detectors.
[Publication and binding](spec/multi-egress-interfaces.md#queue-and-binding-records)

The disposable simulation overlay at DV `9157f92` placed a bare conditional
under the route reset branch, attaching the shift path to the inner
conditional. The primary L=1 run reported `CAPTURE_EDGE` at edge 8 across
unrelated plants. The reset branch now groups its update and a dormant
overlay run gates the plants. This was a verification defect. [Fixed latency and routing](spec/payload-memory.md#fixed-latency-and-routing)

The isolated runner originally deleted its checkout-local failure capture
directory at worktree removal. Case manifests, commands, traces and logs
were retained in the outer run directory. The runner now copies the capture
directory into the permanent ignored run storage before removing the worktree.

The original mixed-length service generator limited each destination to three
live frames and selected from synthetic offered descriptors, with randomized
traffic classes and descriptor-interleaved writes. It already published on
the edge after final write. The classified replay attributes every idle edge
before changing that model. The dense class-0 experiment uses per-ingress
staging and rotating writes and delivers every measured beat at both
latencies. This is a scoped workload-model limitation. [Service evidence](results/multi-egress-memory-tx-qualification.md)

Two follow-up fixture compile failures were verification defects. The initial
balanced drain check at `17a65a8` used an invalid zero literal. The focused
mutation fixture at `bf33f48` used the reserved SV identifier `tagged`. The
repairs are `eadd292` and `d09a1e1`. The latter revision's primary L=2 stage B
mutation run `ef1e6404` then hit all 19 named detectors, but short clean and
neighbor cases reached shutdown before the independent serializer witness
completed. The fixture now waits for both checks under the shutdown watchdog.
All 19 triples passed locally at `eb285f4` (case `d3565462`) and all four
hosted A/B primary configurations passed at `13705dd`.

The focused composed FP-TX model cannot schedule a cell retirement alongside
both an issue and a capture in the observed depth-48 runs with one 65-byte
frame per lane. The other focused covers reached. The slot partition reaches
that triple overlap. General composition remains unresolved. Early serializer
induction failures were repaired with explicit frame shape and idle-position
invariants. The full-width serializer proof then passed at `6d1e680`.

The initial route wiring induction needed a one-hot insert-token invariant.
The first full-width primary L=2 rerun timed out with a 48-step base case
and a 180-second wall limit. The same property set passed unbounded in every
configuration with a 12-step induction depth at `13705dd`, including the
physical payload and cell-reference writes.

The final native coverage audit found 588 open stage-C directional toggle
points. The pooled fixture limits frame ownership and address/rank turnover
more than the A/B campaigns. The archived A/B aggregate also includes
coverage from the expected write-oracle negatives. The remaining coverage
review is open. [Native coverage review](../dv/multi_egress_memory_tx/qualification-boundaries.md#coverage-scope)

### Memory/TX ownership and coverage follow-up

The two-cell focused composed exchange is unreachable because every read
issues by the seventh edge after the first issue and the first cell
retirement needs eight accepted beats after RAM visibility. The turnover
harness preserves the predicate and supplies an independently stalled older
owner and a three-cell successor through production queues and RAM.

The first stage-C prefetch stimulus on `79c3c40` ended with
`POOL_PREFETCH_LOOKUP_AND_RESET` in small L=2. The 192-byte active frame had
already retired a cell before the scheduler's 16-beat successor window.
The corrected small stimulus holds a 129-byte frame, then replays the
maximum-length check independently after reset. The original failure files
are preserved with case `e65ca7b8`.

The native aggregate previously selected every PASS case, including expected
negative simulations. The runner now requires a legal candidate case
classification and keeps separate case provenance for the older selection.

The 2026-12-13 hosted follow-up at `dbb504c` reached the original exchange
predicate in all four production-composed configurations. The selected
ownership partition passed bounded checks through depth 28 primary and 36
small. Unbounded induction remained inconclusive on physical-head ownership
or conservation of occupied cells, and ABC PDR reached its wall limit.
The older primary exploratory cover runs and the initial small L=2
ownership BMC timed out under shorter local limits. These outcomes remain
separate from the passing cover and BMC cases in the follow-up artifacts.

The new pooled workload exercised all applicable native control points
and added 2,976 directional toggle hits. The review keeps a stimulus-only
explanation open. There are 17,780 unresolved toggle points across A/B/C.
[Follow-up qualification](results/multi-egress-memory-tx-qualification.md)

### TM17 native coverage follow-up

The first TM17 pooled rerun lost one previously observed small L=2 falling
transition on `tm_tx_slots.cell_ref[2].address[2]`. The archived raw
database attributed the hit to seed 17. The rerun inserted the policy-pin
witness before the frozen pooled traffic and at its recovery reset. TM17
moved that witness to the start of the new deterministic section, after
the original seed traffic drains. The corrected hosted small L=2 case
restored the transition with the original three seeds.
[First execution](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49067604621) · [Corrected execution](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49068216203)

### Directed native closure findings

The small L=2 compile at DV `1797fcb` used a nonexistent `cell_final`
member of the reduced TX acceptance observation (case `a5423c35`). The
witness now uses the sampled cell return, which the live scoreboard checks
against expected retirement.

The small L=2 range case at DV `ddc8e37` failed `NATIVE_RESERVATION_PEAK`
(case `6a23fb3f`). The driver's sampled pool mailbox contains only the
pre-edge record. Its `after_edge` field is populated separately in the
scoreboard monitor. The previous directed pool-fill guard also referenced
that mailbox field. The new peak witness takes an idle sample and reads the
settled pre-edge credits. The independent scoreboard checks the true
post-edge counts after every update. The corrected range case passed in all
four hosted configurations.
[Hosted retest](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49093394862)

### FP-TX induction and reset follow-up

The archived ownership induction traces start with unreachable model state.
Small L=1 (case `7e2822dd`) counted four reads for an absent successor.
Small L=2 (case `085b4839`) let an outstanding entry name a cell the active
owner had not issued, and admitted six cells for a 185-byte frame. The
strengthened diagnostic (case `2117ac70`) exposed a separate missing
physical-bank invariant. The active remaining count only revealed the
successor bank's inconsistent beat count after promotion. The proof now
checks both banks, complete owner shape and every issued entry against its
owner, position, slot and response age. These are verification findings.
[Archived induction traces](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602#artifacts)

## Independent ingress checker assumed an unconditional full cleanup rotation

FMT-06 permits deferring completion only when the next grant meets the
original deadline under all legal intervening contention. The frozen checker
treated four edges as the required margin on every primary grant, even when
the other ingress lanes had no pending cleanup and no serviced aborts.

In the isolated primary witness, ingress 0 marks at edge 6 and defers at
edge 7. Competitors capture new headers on edge 7. The earliest competing
mark is edge 8, so none can contend before edge 9. Ingress 0 necessarily
receives its second grant on edge 8, before the edge-10 deadline. The old
checker reported `CLEANUP_ACTION` at edge 7. The immediate-completion
neighbor passed.

The checker now bounds intervening arbitration using pending and same-edge
marks and the earliest service of captured or future input. It still requires
immediate completion for four simultaneous zero-cell marks. The recorded
failing sample digest is
`e6606e887904089e3ad9eeb65173d88be38d45a6650ff7c4316e5c9ec83c3b67`.
See [the ingress contract](spec/ingress.md#abort-traversal).

## Independent cleanup prediction rejected a legal two-cell-limit trace

[FMT-06](spec/ingress.md#abort-traversal) bounds the original abort
deadline over all legal intervening contention. The pre-revision checker
speculatively granted future competitors resources from an empty pool.
On a legally established two-cell static queue limit, it rejected an
isolated first deferral with `CLEANUP_ACTION` at edge 7 even though the
queued competitor had to reject on the following edge. The original
sample SHA-256 is
`8383d712e4a6d63e6d0986cb571c48b0b359fa4dccfb3904bb3cc9422cc606d7`.

The simulation checker now uses the known pending set for immediate
inevitability and checks actual state at the completion deadline. The
two-cell replay drains. The legal operations under a four-cell limit
create successive new contenders and the deliberately deferred owner
raises `CLEANUP_BOUND` at edge 10. The earlier isolated deferral failure
and four-mark immediate detector remain preserved. TM20 formal owns
the guarantee against every permitted future.

## Directed storage preload preceded an eligible ingress write

[Registered capture and assembly](spec/ingress.md#service-and-space) and
[old-state writer selection](spec/ingress.md#write-and-publication) require
eight service beats to close the first 64-byte cell. When its first beat
is captured at phase 0, service begins at phase 1 and closes at phase 8.
Its first possible write is phase 9. The directed storage fixture's
phase-8 command is explicitly scoped as an abstract downstream RAM
preload. The observed ingress bytes remain its independent content
reference. This fixture supplies no ingress write-timing evidence.

## TM18 reset coverage counted partial assembly and terminated drains

The [staging contract](spec/ingress.md#service-and-space) counts a
nonempty partial assembly in staging occupancy. The coverage reader
treated any nonzero depth as completed staging. It also treated pending
cleanup as an interrupted drain even after a serviced TLAST ended drain,
contrary to the independent lifetimes in [abort traversal](spec/ingress.md#abort-traversal).

The legacy gates credited both false cases at the observed reset
boundary, edge 18, on both profiles. The corresponding primary/small
partial-only trace hashes are
`b462d67eebe8e673296fd498949fa58876b4297d6f8ad5a2f80a43bfeb4a9bd2` and
`6adceddbb3a1f140e61b15ac8ca986a5e3410fe73aae69b5ce7c9c374f8e7a87`.
The terminated-drain hashes are
`d214455fc85b6cd3f781647f20c5f2c133e67151d3484ce858d29935e7f34643` and
`0686c31ad338f9b7f144984bfa3efebd7c691dd6fcc4023bdb76d3c12bceffae`.

Completed-stage sampling now subtracts the checked partial slot
and requires a remaining completed word. Interrupted drain requires
the actual old settled draining bit. Legal neighbors with a closed
word, simultaneous completed and partial data, and a missing tail
pass after the correction. Both reset witnesses check physical
identity reuse with changed input-derived data. See the
[coverage audit](../dv/ingress_preparation/coverage-audit.md).

## CI source identity and ingress freeze failures

| Disposition | Defect and cause | Correction and regression |
| --- | --- | --- |
| verification-defect | All 24 Memory/TX jobs in run 50321754541 rejected new ingress files because the gate compared every file under `rtl/` to the registered merge. The isolated runner performed a second broad RTL diff. | Bind the registered merge to the ordered simulation and formal manifests, transitive include resolution, production bytes and qualified compile recipes. The isolated build and archive checks use the same identity. Unit fixtures admit an unrelated RTL file and reject changed or missing inputs, manifest edits, include shadowing and compile configuration drift. |
| verification-defect | TM18 preparation tried to prove ancestry from `6abf05a`, a branch commit outside main's squash history. | Require squash commit `cae6a7f`, verify the pinned projection blob, and retain all projected byte checks. A fresh-history test exercises valid descendants and rejects altered manifest, projected bytes or digest, and unrelated ancestry. |

The reviewed TM18 head `0b0330e98b87b024576d346aea821893610e9ee2` and squash
`cae6a7f8e13a8438cdbf6d47d29a7c8566eeffee` both have root tree
`e1db7e104e9f731ac591197fab8629b3ca8fdcb4` and reviewed preparation subtree
`089a2812a9abb1f44b53c01c84a0eb355a70f1b4`. The tree comparison verifies the
complete reviewed preparation source set, with no source files opened for
inspection. The squash parent and its merge base with the reviewed head are
`8405a5b196d5d8ab932d26791fcc757e070aef30`. The historical freeze
`6abf05aebdeaba6140496a92c2dae546dd1f9d08` is an ancestor of the reviewed head.
All three commits record `dv/ingress_preparation/projection.json` as
`3520c6fb3e2324fde74139d61374d41cde074991`. These identities were checked
with `git rev-parse <ref>^{tree}`, `git rev-parse <ref>:<path>`,
`git merge-base` and a name-only tree comparison.
[Original TM18 evidence](../dv/ingress_preparation/execution.md) · [Failing CI](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50321754541)

### Scheduler checkout and failed-job retries

Scheduler sparse checkouts used a partial-clone promisor remote. Run
`50378019684` failed during qualification worktree materialization, and
job `155506980511` in run `50402003987` failed fetching a promised blob during
checkout. Scheduler jobs now fetch and verify complete source objects with a
bounded retry for transport failures, then disable Git transport before sparse
materialization. The infrastructure test makes the remote unavailable and
recreates the isolated worktree with its designer exclusion.

The toolchain cleanup previously deleted the handoff after consumer failure.
Cleanup now follows a successful aggregate of all requested checks. Failed-job
reruns use the successful producer's original artifact identity and rerun
installation validation. [Full retry with checkout failure](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50402003987)

## Ingress stage tail rewinds a prefix that committed on the abort edge

Independent production simulation first detected `WRITE_GRANT` on edge 135
in the small profile with L=1 and the production store, workload `mixed`,
seed 17. The RTL candidate was `f7a135ede38edb34b040cead6d8fb83d6237243b`
and DV was `dbff1fdd542b4bae093aef0a5801f83dc55b52fd`.
The observer recorded lane 1's malformed TLAST and accepted prefix write
on edge 122. A later 64-byte frame closed on edge 134. On edge 135 the
writer selected a non-final stale stage entry. The new frame required a
final position-zero write. [Accepted writes and abort](spec/ingress.md#write-and-publication)

An abort concurrently accepting its own closed head advances the stage
head. The tail rewind counts that accepted head in addition to the closed
entries actually invalidated. The head and tail then refer to different
addresses with zero closed entries. The next close writes at the tail and
the next grant reads the stale head. Repair belongs on RTL PR #56.

Reproduce with an empty small/L=1 datapath with local
reset and RUN per contract, a static limit of 16, no shaping and ready
egress. On one ingress offer a 129-byte frame for destination/class 0/0.
Offer eight full beats without gaps, then an early TLAST on the ninth
full beat. The first closed cell competes while that ninth beat is
serviced. After accepting the malformed TLAST, offer a legal 64-byte
frame immediately, using the same tag and different payload. Expect one
FRAME_ERROR, one COMMITTED and exact delivery of the second payload.
On the ninth-beat service edge, the candidate commits the prefix. Its
cleanup returns that cell. The successor must write its new final cell,
publish the following edge and reach egress. For the legal neighbor put
the early TLAST on the first beat, before any prefix can commit.

The two-frame small/L=1 storage witness reproduced `WRITE_GRANT` at
edge 24. The hosted run reproduced that edge in all 12 boundary and
configuration pairs. The first-beat-abort neighbor passed in each pair.

Bitwuzla BMC with bound 18 independently reached the empty-stage pointer
violation on lane 1 at step 15 on the same RTL candidate.

RTL owner repair `93aa7e8262b7733addc23b9d9189385547d41115` passed both
unchanged witnesses on production storage at L=1 and L=2 in both profiles.
The small trace still committed its prefix at edge 14 and delivered the
successor. Small/L=1 mixed 17 matched the original sampled inputs through
edge 135 and completed through drain at `bedbf7e/faaa122`. Independent
Bitwuzla control BMC passed at depth 18. The L=1 witness retests used DV
`8a4824b054cf65565a9cb95621ac09d8a3b1f39d`, effective tree
`b470cf935747f9375e58b40cf2036b86a6a15bae`. The overlap and its neighbor
subsequently passed all 12 boundary/profile/latency pairs. The last pair,
external RAM primary/L=2, used DV `61551858e5ed64fc81b044d7e8e1c4f079715285`
and effective tree `d317fe53d4a430dafd5e4f81287a65d3b0927a36`.
[Qualification evidence](results/multi-egress-ingress-qualification.md)

## Rejected-frame drain consumes the previous frame's staging suffix count

The existing hosted contention workload, seed 131, stopped in the embedded
`assert_stage_suffix` at the start of edge 715 on ingress 1 in small/L=1.
The primary/L=1 run failed on ingress 3 at edge 3817. No abort-prefix
write preceded either failure. The raw captures show two frames closing
together, an unrelated writer taking the first grant, a new header
rejecting on the delayed lane, and that lane's older final cell writing
on the next edge while the rejected frame drains.
[Hosted production evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/50501293678)

On small edge 712 the affected lane closes its good frame. Admission
rejects its successor on edge 713. The affected lane's old final write on
edge 714 finds the same stored receive slot while service is in drain.
The receiver had already cleared its count of closed cells belonging to
the completed receive context. The write classifies itself as a write
for that context and subtracts one from zero. The design must preserve
older staged owners while discarding the rejected stream.
[Ingress service and staging](spec/ingress.md#service-and-space)

To reproduce on an empty initialized small datapath, use default static
limits and keep both egresses ready. Simultaneously send an eight-beat
60-byte frame on both ingresses. Use full keep for the first seven beats
and keep `0f` with TLAST on the eighth. Immediately follow ingress 1
with a frame whose raw destination is 255, holding TLAST low on the
first two full beats and raising it on the third. Leave ingress 0 idle
after its good frame. Both old writes must complete from their original
contexts, the rejected stream must drain, and both good frames must
commit and deliver. For the legal neighbor raise the rejected frame's
TLAST on its first beat so its drain is complete before the second old
write.

The reduced witness reproduced on small/L=1 with production storage.
The independent `RECEIVING_STAGE_SUFFIX` observer stopped at edge 15
on ingress 1 with zero completed cells, a receive suffix of seven and
drain asserted. The first-beat TLAST neighbor checked 36 edges and
delivered both good frames. The witness used DV
`3d302ba136a835a46082342b938a6f8ffda57441` and effective tree
`e89f62eb51552911613b5bd8564c0373be6d4700`.

RTL owner repair `93aa7e8262b7733addc23b9d9189385547d41115` passed both
unchanged witnesses on production storage at L=1 and L=2 in both profiles.
The small trace still accepted the older final write on ingress 1 at edge
15 while the rejected stream drained, delivered both good frames and
checked all three dispositions. Contention 131 passed through drain in
both L=1 storage profiles with DV `8a4824b054cf65565a9cb95621ac09d8a3b1f39d`,
effective tree `b470cf935747f9375e58b40cf2036b86a6a15bae`. Production
Bitwuzla induction proved the drain-count transition in both L=1 profiles
at `6889c32/a47203f` and both L=2 profiles in `tm20-9ddc94a84b73`.
The overlap and its neighbor passed all 12 boundary/profile/latency pairs.
The last pair, external RAM primary/L=2, used DV
`61551858e5ed64fc81b044d7e8e1c4f079715285` and effective tree
`d317fe53d4a430dafd5e4f81287a65d3b0927a36`. General receiving ownership
proof remains open. [Qualification evidence](results/multi-egress-ingress-qualification.md)

## TM20 fixed scheduler settings failed formal elaboration

The receiving-physical-count proof stopped at elaboration in all four
profile and latency pairs. Slang interpreted nested assignment patterns
for the packed scheduler configuration arrays as scalar assignments.
The independent harness now assigns each queue and port struct by index.
Local elaboration passed for the physical-count, fixed control and
configurable TX groups. The hosted failure remains available with its
source identity and diagnostics.
[Physical-count run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52015655593)

## TM20 overlap coverage lacked queue and link identities

The production coverage observer recorded whether a publication and
pop shared an egress. It did not distinguish a pop from the same queue
or require the old queue to contain exactly one descriptor. The link
cross likewise counted port enables without comparing the three
addresses. The new witnesses check same-queue singleton replacement and
simultaneous append, TX lookup and abort lookup with distinct addresses.
The independent packet, transport and ingress scoreboards still check
ordering, link data and delivery. See the [coverage registry](../dv/ingress_preparation/coverage-registry.md).

## TM20 live drain polling needed a physical idle check

The stimulus polled the DUT's idle output to end an epoch. The end-of-run
scoreboards checked for remaining ownership. They could not distinguish
a false idle advertisement from a later shutdown consequence on the
first incorrect edge. The production scoreboard now checks an asserted
idle output against the independent ownership ledger before the source
acts on it. The focused witness holds egress while the ingress status
drains and uses rejected-only traffic as its legal neighbor.

The clean control passed in the first scoped campaign. The disposable
build stopped before compilation because its source allowlist did not
include the composed datapath file that drives idle. That exact
registered source is now allowed for the disposable copy.
[Initial scoped run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52064958558)

## TM20 arithmetic stimuli reached service before the intended detector

The protected-minimum and alpha-rounding faults changed the discard bit
on the first decision edge. The frozen scoreboard samples service before
checking the decision and therefore reported `SERVICE`. Both controls
and adjacent-boundary neighbors passed. The revised activating headers
terminate early, so both outcomes must discard while the arithmetic
decision still differs. The original results carry no qualification
credit. [Arithmetic trial](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52065796037)

## TM20 held-final witness policy needed an explicit type

The focused held-final harness stopped at Slang elaboration because an
assignment pattern appeared directly in a packed-array element comparison.
An explicitly typed policy constant now supplies the same legal static
configuration. The unbounded TX boundary proofs use their own legal
scheduler environment. [Elaboration failure](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52105747266)

## TM20 descriptor rank check terminated ahead of the independent scoreboard

The disposable descriptor-pool fault exposed the descriptor returned on
that same edge in the old-free rank list. The embedded rank assertion
terminated before the independent oracle could sample its verdict. A
paired replay retained the condition as a logged censor and matched the
captured prefix. The oracle then reported `RANK_FREE` at edge 7. Both the
clean activation and the different queue-credit outcome passed.
[Scoped trial](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52138740743)

## TM20 credit pressure offered traffic on the RUN command edge

The native credit-pressure source required acceptance of its first beat on
edge 4, before registered RUN made capture ready. The corrected sequence
commits RUN on an idle edge before placing the first offer. The native audit
rejected the initial run because it contained no successful witness database.
[First credit-pressure trial](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52142229417)

The small-profile rerun passed. Primary reached the first full queue and
drained it, then its second queue repeated the RUN-edge offer at edge
16,391. The source now sends an idle RUN edge at the start of each queue
epoch. Only the changed primary cases need another trace.
[Follow-up trial](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52143018499)

## TM20 small full-disposition coverage used the wrong evidence source

The acceptance gate required live small-profile full-ring observations.
The frozen coverage registry assigns both directed small logical capacity
identities to sealed structural checks. The gate now requires both
passing fixture records and retains their raw denominators. Primary
full-ring hold and exchange still require checked production observations.
[Small archive acceptance](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/52144239893)
