# Memory and TX qualification boundaries

## FP-TX proof obligations

The open obligations in this table describe the historical partition campaign. The final ownership evidence establishes the small-profile arbitrary-chain proof and the primary contiguous-chain bounded result at both RAM latencies. [Final proof and primary applicability](#fp-tx-reduced-proof-applicability)

Configurations are primary and small at RAM latencies 1 and 2. The harnesses have arbitrary active-low reset after the initial reset sample and arbitrary legal consumer stalls. `prove` uses SMTBMC with Bitwuzla k-induction and `prove-pdr` uses ABC PDR. SBY manifests carry mode, depth, wall limit and source digests. The separate link table uses arbitrary commands and retains its state through reset, since the production link array has no reset port.

| Boundary and premise | Production provider and wiring | Evidence and remaining obligation |
| --- | --- | --- |
| Every read selects a currently eligible requester and preserves cursor order across gaps. | `tm_read_arbiter` receives `tm_tx_reader.eligible` and its one-hot result drives each reader issue. Controller wiring checks the selected lane against the physical reservation. | Full-lane arbiter PASS unbounded in all four configurations at `d3448b6`. |
| Binding writes one physical owner slot with a legal frame and no duplicate live descriptor. The active physical index changes on retirement with a successor. Retirement requires the active frame fully issued. | `tm_frame_slots` and `tm_scheduler_core` provide owner slots, binding write, active index and remaining beats. `tm_memory_tx` forwards the ownership records to the reader. | `reader` PASS unbounded in all four configurations at `251e812` with an independent two-slot caller. It checks repeated bindings, active-before-successor selection and final-cell lookup suppression. Production discharge of the complete ownership premise is open. |
| Nonfinal next-link lookup sees the correct committed successor. Final cells can contain arbitrary retained links. | `tm_cell_links` supplies the asynchronous lookup. The caller must commit links before publish and preserve them for the live chain. | `links` samples an arbitrary concrete address, compares the complete next address, and covers rewriting and concurrent distinct-address operations. The live-chain lifetime and ordering premise remains open across reuse. |
| Legal nonaliasing read and write commands, a prior write of the requested cell, and no consumer use of a response canceled by reset. | `tm_payload_store` selects the configured flat or banked RAM. Controller wiring checks the read command and return data connection. The RX/admission caller must provide a committed, disjoint chain and respect reference lifetime. | Tracked store PASS unbounded in all four configurations at `d3448b6`. One arbitrary address and one payload bit at full address geometry. Joint proof that every issued address belongs to the current owner remains open. |
| A reservation uses pre-edge free credit. Its response fills exactly that physical slot after the configured delay. Retirement uses the buffered list head. | `tm_tx_slots`, `tm_tx_routes` and the controller supply selection, capture and retirement enables. `wiring` checks route delay, 512-bit data and complete cell reference writes at the physical slots, plus serializer head inputs. | `slots` PASS unbounded in all four configurations at `d3448b6`, with one data bit and one reference token. The selected slot is independently checked for pre-edge availability. The complete correspondence between list head and active logical owner across promotion and reuse remains open. |
| External frame length is legal. Visible head data and active metadata stay stable during a held offer. Accepted beats advance remaining length and cell boundaries. | `tm_tx_slots` supplies current head data. `tm_frame_slots` supplies remaining length and metadata. The controller connects these to `tm_tx_serializer` and feeds accepted beats back to the scheduler. | `serializer` PASS unbounded in all four configurations at `6d1e680` with all 512 payload bits symbolic, independent eligibility and arbitrary stalls. The combined scheduler and head premise is open for repeated owners. |
| Only an accepted cell-final returns a cell, and only an accepted frame-final returns a descriptor. Return address and descriptor come from the retired head, with queue from the active owner. | Serializer flags and acceptance go through the actual `tm_memory_tx` connection into `tm_tx_returns`. | `returns` PASS unbounded in all four configurations at `d3448b6`. The integrated `return_path` PASS unbounded with ABC PDR in all four at `251e812` for a legal 60-byte owner. Clean covers reached held and accepted final beats. General once-only retirement follows only after the active owner and head correspondence is discharged. |

The RUN caller must keep RUN and initialization active while ownership or an offer is live, except at reset. RX and admission must publish only completed frames with exclusively owned cells, retain committed links until traversal, and reuse descriptors and addresses only after return. The scheduler proof covers published descriptor transfer through its queue and frame-slot boundaries. The remaining composition invariant relates each ordered reservation to a cell and owner instance through scheduler promotion, physical capture, accepted retirement and reset. [Scheduler proof](../../formal/multi_egress_scheduler/fp-sched.md) · [RX and RAM caller contract](../../docs/spec/payload-memory.md)

At DV `13705dd`, all nine unbounded partitions passed in all four configurations. In primary L=1/2 and small L=1/2 order, reader took 5/5/1/1 s, serializer 4/5/3/3 s, wiring 5/5/1/1 s and slots 3/19/3/7 s. All other proofs and all partition covers took less than one second per configuration at the precision of the SBY clock summary. Proof limit was 600 s, cover limit was 300 s and depth was 48. Wiring and links used induction depth 12. [Hosted artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49026741376#artifacts)

The focused `composed` harness supplies one two-cell frame per lane per reset epoch. The reads of each epoch are issued before the earliest cell retirement because all lanes publish on consecutive edges and issue at most eight reads in total. The slot partition reaches concurrent issue, capture and retirement. The six-occupied-plus-unread coverage requirement applies only to primary. The 65-byte cell/word-boundary alignments `c=e` and `c>e` use the serializer boundary. Slot numbers are implementation-defined within the required lifetime and credit rules.

## Simulation mutation stimuli

Each named SV/UVM stimulus runs against clean RTL and the plant. The legal neighbor uses the same plant-enabled binary. An additional overlay baseline runs with every plant disabled. Faults marked “controlled” would otherwise affect every occurrence of the signal operation. The simulation overlay applies the same erroneous operation to the named legal input subset. Formal overlays use the static mutation.

| Plant | Trigger | Legal neighbor |
| --- | --- | --- |
| `winner` | Multiple lanes request with the idle cursor pointing at an eligible lane. | One requesting lane. |
| `cursor-gap` | Lane 0 grants, then idle preserves the advanced cursor. | Last lane grants and the cursor wraps to zero before idle. |
| `binding-edge` | Tag `5a31` binds before its first legal read opportunity. | Tag `5a30` under controlled activation. |
| `route-early`, `route-late` | Lane 0's single read must capture after the exact latency. | The same read on lane 1 under controlled activation. |
| `capture-slot`, `capture-bubble` | Lane 0 read and response with otherwise idle edges. | The same read on lane 1 under controlled activation. |
| `physical-slot` | First payload bit one exposes a physical write to the next slot. | First payload bit zero under controlled activation. |
| `issue-full`, `retire-credit` | A full six-slot list with more unread work and an accepted cell-final. | A single 64-byte frame where credit is available. |
| `final-link` | A 65-byte frame has an odd final address in the fixture. | A 64-byte frame has an even final address under controlled activation. |
| `offer-late`, `offer-early`, `last-beat` | Tag `5a31` exercises first eligibility and the penultimate beat. | Tag `5a30` under controlled activation. |
| `stall-valid` | A ready-low interval holds an eligible offer. | The same frame with no ready-low interval during an offer. |
| `final-keep` | A 60-byte frame has a partial final beat. | A 64-byte frame has all final bytes valid. |
| `stalled-return` | A frame-final valid beat is held ready-low for three edges. | The same frame with ready high throughout presentation. |
| `early-descriptor` | First cell retires before the 65-byte frame ends. | A 64-byte owner retires its cell and descriptor together. |
| `stale-reset` | Reset with a pending response and restart at the same address with different data. | Reset after complete drain, then restart at that address with different data. |
| `bank-select` | Banked L=2 read of a legal odd address returns data from the wrong bank. | Even-row reads under controlled activation. |

## Coverage scope

Native line, branch, expression and each toggle direction are scored only for `tm_memory_tx*`, `tm_payload_*`, `tm_cell_links`, `tm_read_arbiter` and `tm_tx_*`. The Verilator filter excludes other production files. Native toggle instrumentation excludes locals, integer and underscore-prefixed signals and signals wider than the configured 512-bit limit. Verilator sums repeated instances that share a parameter set. Each archive retains point type, direction, source location, hierarchy and expression for every miss. Integration coverage still checks binding, capture, promotion, parallel queue activity, returns, cleanup overlap, allocation and credit merging. [Scheduler qualification](../../docs/results/multi-egress-scheduler-qualification.md) · [Queue qualification](../../docs/results/queue-qualification.md) · [Pool qualification](../../docs/results/TM07-pool-qualification.md)

The native L=1 line miss at `tm_tx_routes:26` is the zero-iteration loop for additional route stages. Keep bit 0 is high even on a partial last beat. The serializer destination is the physical lane index. The upper QID bits identify the fixed lane, including on the raw production binding signal when binding is absent. The slot-control destination is its physical bank. Length, cell count and traversal position cap the upper bits. The A/B cleanup overlap witness drives only one request address, 4 small and 24 primary, plus idle address zero. The link proof checks an arbitrary address. The B/C scheduling adapters hold legal quantum, packet RR and disabled shaping fixed.

Stage C retires a known scratch cell in the cleanup overlap witness, so the cleanup lookup expression remains unhit. Each egress holds one frame of at most three cells per round, which leaves the successor read/binding expressions and full-credit transitions unhit. Its class-zero traffic, startup-only reset, short frames and first-free batches limit transitions on queue IDs, frame metadata, slot state and low cell/descriptor addresses. The remaining open toggle points include individual successor table entries and lower reservation, return and owner metadata bits. Use the archived point lists to add or review those stimuli.

### Hosted native results

| Stage | Profile | L | Line | Branch | Expression | 0→1 | 1→0 | Open points |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A | primary | 1 | 24/25 | 38/38 | 129/129 | 6,740/7,121 | 6,727/7,121 | 0 |
| A | primary | 2 | 25/25 | 38/38 | 129/129 | 6,746/7,127 | 6,733/7,127 | 0 |
| A | small | 1 | 24/25 | 38/38 | 124/124 | 4,228/4,430 | 4,222/4,430 | 0 |
| A | small | 2 | 25/25 | 38/38 | 124/124 | 4,233/4,435 | 4,227/4,435 | 0 |
| B | primary | 1 | 27/28 | 48/48 | 129/129 | 10,904/11,662 | 10,865/11,662 | 0 |
| B | primary | 2 | 30/30 | 52/52 | 139/139 | 10,912/11,670 | 10,873/11,670 | 0 |
| B | small | 1 | 27/28 | 48/48 | 124/124 | 7,526/8,304 | 7,494/8,304 | 0 |
| B | small | 2 | 30/30 | 52/52 | 134/134 | 7,533/8,311 | 7,501/8,311 | 0 |
| C | primary | 1 | 26/27 | 44/44 | 125/129 | 9,042/12,377 | 8,878/12,377 | 182 |
| C | primary | 2 | 28/28 | 46/46 | 130/134 | 9,048/12,384 | 8,886/12,384 | 182 |
| C | small | 1 | 26/27 | 44/44 | 120/124 | 6,800/8,709 | 6,686/8,709 | 110 |
| C | small | 2 | 28/28 | 46/46 | 125/129 | 6,805/8,715 | 6,689/8,715 | 114 |

These counters are the native passing-case aggregate. Expected write-oracle fault detections also contribute to A/B collection. The compact archives carry every unhit point. An independent legal-stimulus-only recount of A/B remains open because the raw archives exceed the workspace transfer limit.

## Sequential production overlap

In the single-frame regression, let `I` be the first issue edge. Every lane publishes on consecutive edges, each lane needs two reads, and no lane can fill its six slots. After the first request, the scalar RR arbiter has a requester on every edge until the `2*N_TX` reads are issued. The last issue is at `I + 2*N_TX - 1`, at most `I + 7`. Capture occurs at `I + L`, visibility begins at `I + L + 1`, and the earliest cell retirement is the eighth accepted beat at `I + L + 8`. A sink stall can only move retirement later. Reset cancels the epoch. This makes the exchange unreachable under the focused traffic model.

The turnover harness supplies three disjoint committed chains per lane, with lengths 65, 129 and 65. It prewrites all cells and links through real production interfaces. It publishes the active descriptors on consecutive edges and staggers successors four edges apart. Let `P` be lane zero's successor publication. The scheduler can bind at `P+1` because a 65-byte owner has at most nine remaining beats. The successor can issue at `P+2`, `P+3` and `P+4` after both active reads. Its first capture coincides with another issue at `P+3` for L=1 or `P+4` for L=2. Independent ready permits the active eighth accepted beat on that edge. The same-lane cover requires a nonfinal return of descriptor/address zero and a successor issue and capture to lane zero. The original exchange predicate is also checked. Three final returns on every lane witness continued traffic without reset.

## Ownership and legal native counts follow-up

| Boundary | Consumed contract and source | Guarantee or limitation |
| --- | --- | --- |
| Binding and scheduler | A committed frame is published after its writes and links. Dispatch uses the selected queue and its old-state window. The existing production scheduler and queue qualifications establish those cuts. | The single-lane ownership harness feeds contract-legal bindings to the real frame-slot block. It compares active and successor records, remaining beats and promotion with independently updated logical owners. |
| Read issue and capture | The arbiter partition supplies the winner and the controller wiring partition supplies the real grant and capture routing. The links and payload-store partitions supply correct data at committed addresses. | The harness admits any grant opportunity and compares the reader and all six physical slots against an independently aged ledger. It checks active-before-successor issue order, physical credit, physical occupancy, reference and buffered token. |
| Chain and lifetime | The independent caller keeps one or two distinct live descriptors, type-correct frame lengths, disjoint still-live address ranges, and pre-edge-only address reuse. The selected lifetime is a one-time symbolic mark independent of IDs and payload. | This historical model used contiguous chains with arbitrary bases. The final small-profile ownership proof accepts arbitrary committed chains. Primary retains a contiguous-chain BMC and production fragmented-chain simulation. [Final proof and primary applicability](#fp-tx-reduced-proof-applicability) |
| Serialization and returns | The physical head is interpreted by the established serializer and production return wiring. The RAM data token is stable for a frame and hardware supplies the registered response. Ready is arbitrary. | The harness compares head lifetime and position with the active record, and checks accept, accepted cell-final and frame-final. Production wiring supplies the lane, queue, descriptor and address. The held-final mutation remains an independent check on the actual return connection. |
| Reset | Two initial asserted samples and arbitrary later reset. The array may retain old contents when reset cancels the response. | The lane proof checks cancellation and fresh slot state. The pooled sequence resets after a sampled issue, then writes a new frame with the same tag and different data. |

Native coverage is now selected from case manifests tagged `legal` on the candidate build. The frozen directed regression still runs with detector qualification. The same directed stimuli run separately with detector qualification disabled for native scoring. Capability probes, the functional coverage aggregator, expected-negative writes, checker qualification replays and disposable RTL overlays are excluded from the legal aggregate. CI emits the input classifications and database digests, legacy selection counts, legal-only counts, adjusted denominators and a disposition per unhit point. Stimulus-dependent misses remain open unless a demonstrated applicable boundary discharges them.
### Follow-up native results

Each cell gives the prior hosted native count, the legal-only follow-up count, and the follow-up count after dispositions, in that order. Each count is hit/denominator. A single value applies to all three. [Prior run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49026741376) · [Follow-up run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602)

| Stage | Profile | L | Line | Branch | Expression | 0→1 | 1→0 | Open |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A | primary | 1 | 24/25 → 24/25 → 24/24 | 38/38 | 129/129 | 6,740/7,121 → 6,740/7,121 → 6,740/6,760 | 6,727/7,121 → 6,727/7,121 → 6,727/6,751 | 44 |
| A | primary | 2 | 25/25 | 38/38 | 129/129 | 6,746/7,127 → 6,746/7,127 → 6,746/6,766 | 6,733/7,127 → 6,733/7,127 → 6,733/6,757 | 44 |
| A | small | 1 | 24/25 → 24/25 → 24/24 | 38/38 | 124/124 | 4,228/4,430 → 4,228/4,430 → 4,228/4,235 | 4,222/4,430 → 4,222/4,430 → 4,222/4,230 | 15 |
| A | small | 2 | 25/25 | 38/38 | 124/124 | 4,233/4,435 → 4,233/4,435 → 4,233/4,240 | 4,227/4,435 → 4,227/4,435 → 4,227/4,235 | 15 |
| B | primary | 1 | 27/28 → 27/28 → 27/27 | 48/48 | 129/129 | 10,904/11,662 → 10,904/11,662 → 10,904/11,112 | 10,865/11,662 → 10,865/11,662 → 10,865/11,087 | 430 |
| B | primary | 2 | 30/30 | 52/52 | 139/139 | 10,912/11,670 → 10,912/11,670 → 10,912/11,120 | 10,873/11,670 → 10,873/11,670 → 10,873/11,095 | 430 |
| B | small | 1 | 27/28 → 27/28 → 27/27 | 48/48 | 124/124 | 7,526/8,304 → 7,526/8,304 → 7,526/8,007 | 7,494/8,304 → 7,494/8,304 → 7,494/7,996 | 983 |
| B | small | 2 | 30/30 | 52/52 | 134/134 | 7,533/8,311 → 7,533/8,311 → 7,533/8,014 | 7,501/8,311 → 7,501/8,311 → 7,501/8,003 | 983 |
| C | primary | 1 | 26/27 → 26/27 → 26/26 | 44/44 | 125/129 → 129/129 → 129/129 | 9,042/12,377 → 9,530/12,377 → 9,530/11,792 | 8,878/12,377 → 9,409/12,377 → 9,409/11,763 | 4,616 |
| C | primary | 2 | 28/28 | 46/46 | 130/134 → 134/134 → 134/134 | 9,048/12,384 → 9,536/12,384 → 9,536/11,799 | 8,886/12,384 → 9,415/12,384 → 9,415/11,770 | 4,618 |
| C | small | 1 | 26/27 → 26/27 → 26/26 | 44/44 | 120/124 → 124/124 → 124/124 | 6,800/8,709 → 7,016/8,709 → 7,016/8,384 | 6,686/8,709 → 6,938/8,709 → 6,938/8,371 | 2,801 |
| C | small | 2 | 28/28 | 46/46 | 125/129 → 129/129 → 129/129 | 6,805/8,715 → 7,022/8,715 → 7,022/8,390 | 6,689/8,715 → 6,944/8,715 → 6,944/8,377 | 2,801 |

The same-execution case-selection comparison is recorded in each JSON artifact under `legacy_selection` and `denominators`.

The same-execution count was identical under both selection rules in all eight A/B campaigns. The archived case list separates the expected negatives and detector runs from the legal cases. An independent recount regenerated the four C aggregates from the archived instrumented databases and checked each database digest. The compact A/B archives expose the classification, digest and count records. Their raw result archives exceed the workspace transfer limit.

Across all C configurations, the follow-up hit 16 additional expressions and 2,976 additional directional toggles. The exact native point keys were compared with the prior archived C results. All previously hit points remained hit. The profile-specific slot occupancy, successor promotion, concurrent lookup and cancelled route witnesses appeared in each of the 12 pooled seed logs. The remaining 14,836 C toggle points stay unresolved. The earlier review accepted some stimulus-specific explanations as exclusions, so its unresolved totals use different criteria. The follow-up keeps stimulus-only ceilings open. The A/B reports separately list 118 and 2,826 open toggle points.

### Hosted overlap witnesses

Depth-96 SMTBMC with Bitwuzla passed on DV `dbb504c`. The table gives SBY's one-based cover step and the harness phase from the same-egress trace. All issue, capture and return events are lane zero. Slot 0 retires active descriptor 0, address 0 and queue 0 on its eighth accepted beat. The descriptor remains live for the ninth beat. The capture fields refer to the read issued L edges earlier.

| Profile | L | Cover step / phase | Issue descriptor / position / address / slot | Capture descriptor / position / address / slot | Promotion cover step | Three finals on every lane |
| --- | ---: | ---: | --- | --- | ---: | ---: |
| Primary | 1 | 50 / 47 | 4 / 1 / 3 / 3 | 4 / 0 / 2 / 2 | 50 | 89 |
| Primary | 2 | 51 / 48 | 4 / 2 / 4 / 4 | 4 / 0 / 2 / 2 | 51 | 90 |
| Small | 1 | 36 / 33 | 2 / 1 / 3 / 3 | 2 / 0 / 2 / 2 | 36 | 67 |
| Small | 2 | 37 / 34 | 2 / 2 / 4 / 4 | 2 / 0 / 2 / 2 | 37 | 68 |

### Hosted ownership results

| Profile | L | Bitwuzla prove, depth 24 | ABC PDR | Deepest passing Bitwuzla BMC | Next attempted BMC |
| --- | ---: | --- | --- | --- | --- |
| Primary | 1 | INCONCLUSIVE, `a_head_owner`, 106.7 s | TIMEOUT, 480 s | 28, 286.1 s | 36, TIMEOUT at 360 s |
| Primary | 2 | INCONCLUSIVE, `a_cell_conservation`, 72.2 s | TIMEOUT, 480 s | 28, 194.1 s | 36, TIMEOUT at 360 s |
| Small | 1 | INCONCLUSIVE, `a_cell_conservation`, 30.0 s | TIMEOUT, 480 s | 36, 321.1 s | 48, TIMEOUT at 360 s |
| Small | 2 | INCONCLUSIVE, `a_head_owner`, 28.5 s | TIMEOUT, 480 s | 36, 336.0 s | 48, TIMEOUT at 360 s |

The wall limits were 180 seconds for Bitwuzla prove, 480 seconds for ABC PDR and 360 seconds per BMC bound. The Bitwuzla induction failures concern the matching of head, active descriptor, position and lifetime, or conservation of occupied slots against issued-but-unretired cells. The passing BMC bounds cover samples 0–27 or 0–35, including two initially asserted reset samples. With a minimum-size frame of eight accepted beats and ideal ready and issue opportunities, these windows can contain at most two complete primary lifetimes or three complete small lifetimes. Later arbitrary stalls or reset reduce the completed count.

The ownership cover run passed at depth 64. Successor prefetch and reset with outstanding work reached step 5 in every configuration. Prefetched promotion reached step 13 at L=1 or 14 at L=2. Address reuse with the earlier descriptor live and descriptor reuse with the same tag and changed data reached step 14 at L=1 or 15 at L=2. The prior stage-B directed exchange, promotion, link/reuse and reset witnesses and the final stage-C pool witnesses cover the corresponding behaviors in production simulation. Fragmented-chain lifetime composition was open at this historical execution. The final small-profile proof established it for arbitrary committed chains at both latencies, subject to the documented caller contract. [Historical artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602#artifacts) · [Final proof and primary applicability](#fp-tx-reduced-proof-applicability)

## TM17 archived Pareto

The archived point keys from DV `dbb504c` identify 17,780 unresolved counters in 208 distinct source-signal families. A family groups a module, source line and field across array coordinates. The generated mapping retains each stage, profile, latency, native hierarchy, parameter page, bit and direction. [Baseline hosted archives](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602#artifacts)

| Suspected common cause | Baseline points | Distinct families | Target |
| --- | ---: | ---: | --- |
| Inactive scheduler policy configurations | 7,620 | 18 | Apply legal complementary policy settings on the real wrapper pins while halted. Restore packet RR before RUN. |
| Address, descriptor or link turnover | 5,542 | 74 | Queue legal frames with the real pool and drain after both address and descriptor high bits participate. |
| Owner metadata or partial beats | 2,034 | 50 | Publish complementary tags and varied class and ECN on active/successor pairs for each egress. |
| Signal context requiring review | 1,564 | 48 | Inspect actual driving logic and native parameter page before classifying. |
| Resource and traversal range | 780 | 6 | Observe full pool depth and prove the profile-specific count bounds for individual frame reservations. |
| Ownership or simultaneous transitions | 240 | 12 | Observe both owners and prefetched cells on each egress during actual scheduling. |

The baseline archives list every miss. The initial Pareto matched 2,786 C misses to unresolved B points of the same profile and latency under matching native source and parameter keys. The final review compares those archived misses with the full A/B point universe. It reconstructs the archived hit mask from the complement of the miss list after checking candidate and tool identities, coverage filters, point keys and all five native denominators. The correspondence also checks the native parameter page, source coordinates and local hierarchy, including the root of the production system shared by B and C. Only local data movement in the serializer or payload store can receive matching B credit. Integration controls keep their own disposition.

## TM17 legal stimulus and dispositions

The legal B and C cases drive complementary scheduler mode, class, quantum, refill rate and capacity values through the production wrapper while RUN is low. The fixture checks that publication and writes are inactive. It restores packet RR and disabled shaping before resuming legal packet service. Stage C presents a 65-byte active frame and a 129-byte successor with complementary tags on every egress. It then fills the real pool with 167 frames in primary and eight in small, with one stalled destination. The live scoreboard checks granted descriptors, materialized cells, returned references and counts, and complete drain.

The archived legal case selection includes passing simulations of the original, unmodified candidate. Detector qualification, expected negatives, capability probes and fault overlays do not enter the native aggregate. The reconciliation records a SHA-256 digest for each selected database and the native merge, the raw denominator by metric and exact counter equality between the two merges. The point catalog retains every zero and nonzero native key.

The additional structural rule applies only to the egress destination field in the wired controller and production wrappers. Each offer carries its physical serializer destination. The additional contract rule applies only to `tm_memory_tx_pooled.reserve_cells` above the configured maximum legal reservation of 24 cells in primary or three in small. The prior constant and contract rules and the L=1 route rule remain scoped as listed above. Each missed point retains its rule and evidence, including its native source, field, bit, direction and elaborated instance. No stimulus-dependent range was used as an exclusion.

## TM17 hosted native results

**COVERAGE HOLD.** RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2` ran with DV `47d8302003de55f9d047ff85227fe7df36dbbc95` and combined tree `a1c558f71a84ea7a9dce09f5b46e31c50928ebe7`. All 12 campaigns passed. The 880 legal databases independently reproduced the complete native counts on their runners before artifact compression. The comparison found 11,870 additional hits and zero lost baseline hits. The revised review retained the full raw denominator for every metric and configuration. [Hosted execution](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49068216203)

All eight standalone and composed campaigns retained their expected event detectors, all 18 reset/reuse bins, and full combined and random-only functional closure. Together they passed 800 workload cases, 40 cold replays, eight all-length sweeps and four composed stress cases. The four pooled campaigns retain three seeds each. The earlier reports retain the formal, mutation and timing evidence.

Each metric gives raw hit/total followed by hit/total after justified exclusions when the denominator changes. Exclusions total six line points, 4,746 rising toggles and 4,990 falling toggles. The raw misses excluded by rule comprise 9,324 contract constraints, 412 constants and six unreachable L=1 route lines. The remaining 2,612 rising and 2,998 falling counters account for the entire HOLD.

| Stage | Profile | L | Line | Branch | Expression | 0→1 | 1→0 | Cross-boundary credit | Unresolved |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A | primary | 1 | 24/25 → 24/24 | 38/38 | 129/129 | 6,740/7,121 → 6,740/6,756 | 6,727/7,121 → 6,727/6,743 | 0 | 32 |
| A | primary | 2 | 25/25 | 38/38 | 129/129 | 6,746/7,127 → 6,746/6,762 | 6,733/7,127 → 6,733/6,749 | 0 | 32 |
| A | small | 1 | 24/25 → 24/24 | 38/38 | 124/124 | 4,228/4,430 → 4,228/4,234 | 4,222/4,430 → 4,222/4,228 | 0 | 12 |
| A | small | 2 | 25/25 | 38/38 | 124/124 | 4,233/4,435 → 4,233/4,239 | 4,227/4,435 → 4,227/4,233 | 0 | 12 |
| B | primary | 1 | 27/28 → 27/27 | 48/48 | 129/129 | 11,064/11,662 → 11,064/11,104 | 11,029/11,662 → 11,029/11,071 | 0 | 82 |
| B | primary | 2 | 30/30 | 52/52 | 139/139 | 11,072/11,670 → 11,072/11,112 | 11,037/11,670 → 11,037/11,079 | 0 | 82 |
| B | small | 1 | 27/28 → 27/27 | 48/48 | 124/124 | 7,990/8,304 → 7,990/8,005 | 7,976/8,304 → 7,976/7,992 | 0 | 31 |
| B | small | 2 | 30/30 | 52/52 | 134/134 | 7,997/8,311 → 7,997/8,012 | 7,983/8,311 → 7,983/7,999 | 0 | 31 |
| C | primary | 1 | 26/27 → 26/26 | 44/44 | 129/129 | 10,692/12,377 → 10,692/11,756 | 10,541/12,377 → 10,541/11,715 | 0 | 2,238 |
| C | primary | 2 | 28/28 | 46/46 | 134/134 | 10,703/12,384 → 10,703/11,763 | 10,552/12,384 → 10,552/11,722 | 0 | 2,230 |
| C | small | 1 | 26/27 → 26/26 | 44/44 | 124/124 | 8,208/8,709 → 8,208/8,375 | 8,112/8,709 → 8,112/8,359 | 0 | 414 |
| C | small | 2 | 28/28 | 46/46 | 129/129 | 8,214/8,715 → 8,214/8,381 | 8,118/8,715 → 8,118/8,365 | 0 | 414 |

| Stage C comparison of unresolved points | Archived C | Current C |
| --- | ---: | ---: |
| Matching B point hit | 7,664 | 3,918 |
| Matching hit only in A | 6 | 6 |
| Matching earlier point with zero hits | 2,780 | 180 |
| No identical earlier native point | 4,386 | 1,192 |
| Pooled-wrapper points within the unmatched row | 4,292 | 1,182 |
| Total unresolved | 14,836 | 5,296 |

The pooled-wrapper points directly observe the actual pool interface. Matching earlier hits include address, owner metadata and credit signals with different legal caller behavior in C. They provide stimulus leads. The remaining C points earn zero credit under the shared serializer/RAM datapath rule.

### Ranked remaining families

The review artifact gives all 103 families in descending point count, with exact directions, bit ranges, instances, suspected causes and proposed resolutions. The highest-count families follow. [Complete ranked list and point mapping](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49070083347/artifacts/16657319595)

| Rank | Production field | Points | Reason and proposed resolution |
| ---: | --- | ---: | --- |
| 1 | `tm_memory_tx_pooled.held[][]` | 604 | Only one queue reaches full occupancy. Rotate high-water fill and drain across every legal lane and class. |
| 2 | `tm_cell_links.successors[][]` | 186 | First-free traffic gives individual small-profile entries limited successor values. Hold and release blockers to rewrite the same predecessors with complementary legal successors. |
| 3 | `tm_memory_tx.next_owner[].metadata.length[]` | 174 | Few lengths bind as successors on every lane. Exercise the legal lengths around byte and cell boundaries and verify they bind while the previous owner remains live. |
| 4 | `tm_memory_tx_system.next_owner[].metadata.length[]` | 174 | The same length path appears at the system output. Check the same successor sequence at both observations. |
| 5 | `tm_memory_tx.abort_lookup.address[]` | 136 | The existing overlap uses a narrow set of scratch addresses. Abort fragmented allocations with varied high and low addresses while TX retires. |
| 6 | `tm_memory_tx.cleanup_lookup.address[]` | 136 | Vary the address of the pending cleanup owner and check its lookup alongside TX on both RAM latencies. |
| 7 | `tm_memory_tx.next_owner[].metadata.first_cell[]` | 120 | Low-rank allocation dominates successor binds outside the full-pool queue. Keep lower addresses occupied, then publish high-address successors on every lane. |
| 8 | `tm_memory_tx_system.next_owner[].metadata.first_cell[]` | 120 | The system sees the same successor path. Check the allocated first cell at both observations. |
| 9 | `tm_memory_tx.active_owner[].metadata.first_cell[]` | 98 | High-address traffic is concentrated on one destination. Rotate the stalled destination and check high and low addresses after binding and promotion. |
| 10 | `tm_memory_tx_system.active_owner[].metadata.first_cell[]` | 98 | Apply the same lane rotation and check the promoted owner address at the system output. |

## Directed native closure round

The base RTL is `582ba3cae05fa85efcd0ade827d56ef567bd11d2`. The frozen regression and its original coverage stay archived at DV `47d8302003de55f9d047ff85227fe7df36dbbc95`. The original pooled seeds 17, 31 and 53 retain their sequences. The two added C cases use deterministic stimulus. At A and B, the extra cleanup sequence extends the legal directed case. Stage A supplies the controller's legal caller records. Stage B exercises the composed queue, scheduler and link RAM. Stage C obtains every descriptor and cell from the production allocator. [Frozen hosted evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49068216203)

| Directed sequence | Functional hazard | Live checker |
| --- | --- | --- |
| A/B complementary cleanup addresses during a TX final | A cleanup lookup can select the wrong link or interfere with the accepted destination return. | `check_caller` validates the abort owner and link. `check_read`, `check_stream` and the return comparison validate TX. |
| C staged full reservations, materialization and rotation over each lane and class | Reservation credit can disappear between grant and materialization. TX and a high-rank abort can double-release credit or the wrong address or descriptor. | `check_pool` compares the independent allocator ledger before and after each edge. `check_stream` checks packet bytes, ordering and retirement. `finish_pool` checks complete recovery. |
| C partial materialization for every reserve count and ingress | Aborting a frame with unused reservations can leak credits or return the wrong count. | `check_pool` compares the released reservation to the independent owner's remaining credit and checks the resulting per-queue and global credits. |
| C successor lengths around beat and cell boundaries on every lane | A successor might become active early, inherit stale metadata, traverse the wrong length or retire with a wrong final keep. | `check_caller`, the physical frame commit check, `check_read` and `check_stream` check the owners, RAM and offers. |
| C high-address owners with low addresses still occupied, followed by fragmented cleanup | Reused slots or links can select the wrong high-address cell during promotion. A concurrent abort can corrupt a TX return or its payload. | `check_read`, the physical slot commit check, `check_caller`, `check_stream` and `check_pool` compare ownership, payload, traversal, retirement and the merged credit delta. |
| C small-profile link rewrite through allocator blockers | A rewritten predecessor can reuse a stale successor or read a returned cell. | `check_caller` and the physical write/link check validate the committed chain. `check_read` and `check_stream` compare the actual link walk and delivered data. |

The added boundary assertions compare binding, active and successor records, remaining beats and egress records at both the system and controller pins during the new cases. The live scoreboard independently checks the transaction against the ordered-owner model.

Three additional rules leave earlier dispositions in place. B/C reader binding queue-ID bits above the class encode the fixed egress from `tm_queues.selected_qid`, including on absent bindings. C abort completion releases at most the original frame reservation of 24 cells in primary or three in small. Small C first-free allocation can give address 15 to a final cell. Allocating address 15 requires every smaller address occupied and consumes the last physical cell. A predecessor would still need an unmaterialized reservation, so that table entry has no legal append. Neighboring class bits, reachable release bits, and address 14 retain their original scoring.

### Hosted directed closure results

**COVERAGE HOLD.** All 12 campaigns passed with DV `e82288a4ed9b0aaa5af6cfae78c7f570f0f33df8` and combined tree `ae928279afb3d177893d0bb064ea659f9bb06076`. Each runner independently merged its selected raw legal databases with Verilator before compression. The 12 aggregates cover 888 legal databases and reconcile point for point. The raw point universe matches the frozen coverage baseline exactly. The run added 5,520 hits and lost zero. The three new rules explain 64 previous misses, including 12 fixed binding bits, 36 abort credit bits and 16 final-address link counters. [Hosted run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49093394862)

A and B reached zero unresolved points. C retains 26 falling toggles across three families. All adjusted line, branch and expression obligations are covered. Each of the 26 has a hit on the corresponding B counter. The pooled reset obligation stays at C and receives zero cross-boundary credit. [Native correspondence and point-level audit](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49093394862/artifacts/16668620774)

The native denominators below show raw hit/total and the adjusted count when an exclusion changes the denominator. New and lost compare native hits with the frozen catalog regardless of disposition. The eight A/B runs retained all expected event detectors, all 18 reset/reuse bins, and full combined and random-only functional closure. They passed 800 workload cases, 40 cold replays, eight all-length sweeps and four composed stress cases. All 12 original pooled seed executions and all eight deterministic pooled executions passed.

| Stage | Profile | L | Line | Branch | Expression | 0→1 | 1→0 | New | Lost | Open |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A | primary | 1 | 24/25 → 24/24 | 38/38 | 129/129 | 6,756/7,121 → 6,756/6,756 | 6,743/7,121 → 6,743/6,743 | 32 | 0 | 0 |
| A | primary | 2 | 25/25 | 38/38 | 129/129 | 6,762/7,127 → 6,762/6,762 | 6,749/7,127 → 6,749/6,749 | 32 | 0 | 0 |
| A | small | 1 | 24/25 → 24/24 | 38/38 | 124/124 | 4,234/4,430 → 4,234/4,234 | 4,228/4,430 → 4,228/4,228 | 12 | 0 | 0 |
| A | small | 2 | 25/25 | 38/38 | 124/124 | 4,239/4,435 → 4,239/4,239 | 4,233/4,435 → 4,233/4,233 | 12 | 0 | 0 |
| B | primary | 1 | 27/28 → 27/27 | 48/48 | 129/129 | 11,104/11,662 → 11,104/11,104 | 11,069/11,662 → 11,069/11,069 | 80 | 0 | 0 |
| B | primary | 2 | 30/30 | 52/52 | 139/139 | 11,112/11,670 → 11,112/11,112 | 11,077/11,670 → 11,077/11,077 | 80 | 0 | 0 |
| B | small | 1 | 27/28 → 27/27 | 48/48 | 124/124 | 8,005/8,304 → 8,005/8,005 | 7,991/8,304 → 7,991/7,991 | 30 | 0 | 0 |
| B | small | 2 | 30/30 | 52/52 | 134/134 | 8,012/8,311 → 8,012/8,012 | 7,998/8,311 → 7,998/7,998 | 30 | 0 | 0 |
| C | primary | 1 | 26/27 → 26/26 | 44/44 | 129/129 | 11,750/12,377 → 11,750/11,750 | 11,697/12,377 → 11,697/11,707 | 2214 | 0 | 10 |
| C | primary | 2 | 28/28 | 46/46 | 134/134 | 11,757/12,384 → 11,757/11,757 | 11,704/12,384 → 11,704/11,714 | 2206 | 0 | 10 |
| C | small | 1 | 26/27 → 26/26 | 44/44 | 124/124 | 8,368/8,709 → 8,368/8,368 | 8,348/8,709 → 8,348/8,351 | 396 | 0 | 3 |
| C | small | 2 | 28/28 | 46/46 | 129/129 | 8,374/8,715 → 8,374/8,374 | 8,354/8,715 → 8,354/8,357 | 396 | 0 | 3 |

### Directed closure ranking

All 26 remaining pooled points are falling toggles of the upper successor queue-ID bits. A valid slot stores the physical destination in those bits. Retirement clears presence and retains the raw queue ID. The added successor sequences run after the existing reset witness, so reset never clears a populated successor on the nonzero lanes in these cases. The proposed case is **Reset with a live nonzero-egress successor**. Bind the successor, reset with its RAM read outstanding, then allocate and deliver a new frame with different data. Check cancellation, slot ownership, payload and credit recovery in the existing scoreboard.

| Rank | Field | Exact points | Why it stays open and disposition |
| ---: | --- | ---: | --- |
| 1 | `tm_memory_tx.next_owner[].qid[]` | 10 | The controller retains the raw upper queue-ID bits through promotion. **(a)** Reset with a live nonzero-egress successor. |
| 2 | `tm_memory_tx_system.next_owner[].qid[]` | 10 | The system output carries that same retained record. **(a)** Check this observation in the same reset sequence. |
| 3 | `tm_tx_reader.next_owner.qid[]` | 6 | The reader sees the same bits through its per-egress local record. **(a)** Check cancellation and the subsequent read lifetime in the same reset sequence. |

## FP-TX reduced proof applicability

The mandatory small profile proof uses the production frame slots, reader, route pipeline, data slots, serializer and return wiring at L=1 and L=2. It permits arbitrary sink readiness, issue opportunities, bindings, reset and identifier reuse. The primary gate uses the same ownership assertions at depth 28 with the primary descriptor, address, frame-size and remaining-beat widths. Both profiles have two frame owners and six physical data slots. The entry-to-owner relation, ring wrap, response age, pre-edge credit, feedback and retire ordering use the same logic and invariants. Primary changes the frame and pool geometry and the number of independent lanes. Its maximum-frame, high-rank and simultaneous-lane hazards retain their production simulation, pooled coverage and bounded evidence.

The proof takes binding records at the scheduler boundary. The production scheduler and queue proofs supply ordered, eligible binding and stable publication. The RX caller supplies a complete committed chain, distinct cells within a frame, unique simultaneous live descriptor ownership and no reuse of a pre-edge live cell. The harness admits any ordered list of up to three distinct physical cell addresses in small. It permits reuse of the retired prefix while the earlier descriptor is still live. The address supplied for a nonfinal lookup is the committed next element of that list. The independent reader assertion checks the requested address and position before consuming that guarantee. The link partition and production wiring guarantee the returned next address for the held committed chain. This composition keeps ordering independent of address magnitude. Primary BMC retains contiguous-chain inputs at the full primary geometry, with fragmented production coverage preserved separately.

The ghost ledger records descriptor, position, address, one selected lifetime and an independent payload bit for each issued cell. At most one lifetime per reset epoch carries the symbolic mark. Repeated descriptors can therefore be distinguished from that lifetime even with repeated tags. The normal datapath and full-width serializer partitions establish bitwise transport and control independence from payload values. The ownership harness uses one replicated token to prove which lifetime supplies the data. It asserts valid frame shape, both physical frame-bank beat counts, absent-owner zero state, descriptor and lifetime separation, active and successor issue counts, widened occupancy, every occupied ordered entry, physical slot identity including outstanding references, and the correspondence between each response stage and the ledger. Acceptance and return assertions compare the physical head with that ledger. Reset empties the ghost lifetimes, route valid bits and slot states. The store and link guarantees depend on RX honoring publication and retention, including across abort, reuse and reset.

### Archived induction diagnosis

These are induction starts at DV `dbb504c`. The reset base cases passed at the recorded bound. [Archived formal artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602#artifacts)

| Configuration | Earliest inconsistent state | Classification |
| --- | --- | --- |
| Small L=1, `a_cell_conservation` | At step 0, a 184-byte owner claimed 14 cells. An absent successor accounted for four reads, leaving five charged entries from one active pending cell. A later bind replaced the absent record and exposed the credit mismatch. | Unreachable start with missing shape, absence and per-entry ownership assertions. |
| Small L=2, `a_head_owner` | At step 0, a 185-byte owner claimed six cells and only one active read. The absent successor supplied a phantom read. Ledger entry 1 already claimed the next active position and later presented a position the model had retired. | Unreachable start with missing shape and outstanding entry ownership assertions. |
| Primary L=1, `a_head_owner` | At step 0 both owners were absent with two charged entries. A new frame at first address 17 inherited the buffered address 1004. | Unreachable start with ownerless reservations. |
| Primary L=2, `a_cell_conservation` | At step 0 the active read and retired counts were both 12. Four charged entries came from an absent successor, which later became active with stale state. | Unreachable start with ownerless reservations. |

An initial strengthened small L=2 induction trace then exposed a missing physical-bank relationship. The logical successor had 24 beats, but its physical bank held one beat. The mismatch became visible only on promotion, when the bank drove the active remaining count. The harness now asserts matching beat counts for both banks while occupied and relates each explicit chain root to the published first address.

## Final hosted FP-TX evidence

The required ownership matrix ran against RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2` with DV `3db1706631e01fe4b79655cf318db37a6ee07017` and combined tree `6f264fd6a8ebb85045410732b6fd8719d2713b9e`. Both small-profile proofs passed their base cases and temporal induction. The primary checks passed depth-28 BMC. The existing depth-17 composed checks and depth-96 composed overlap covers passed in all four configurations. [Hosted proof logs and traces](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334#artifacts)

| Profile | RAM latency | Ownership and conservation | Ownership cover endpoint |
| --- | ---: | --- | --- |
| Small | 1 | Unbounded PASS, induction depth 4 | All 12 reached by step 30 |
| Small | 2 | Unbounded PASS, induction depth 4 | All 12 reached by step 31 |
| Primary | 1 | BMC PASS, depth 28 | All 11 reached by step 30 |
| Primary | 2 | BMC PASS, depth 28 | All 11 reached by step 31 |

| Witness | L=1 cover step | L=2 cover step |
| --- | ---: | ---: |
| Descending link lookup, small symbolic chain | 4 | 4 |
| Successor prefetch and reset with work outstanding | 5 | 5 |
| Same descriptor and address reused after reset with a different token | 6 | 6 |
| Prefetched promotion, issue during promotion, and concurrent issue/capture/retirement | 13 | 14 |
| Live-owner cell reuse and descriptor reuse with repeated tag | 14 | 15 |
| Three completed lifetimes | 30 | 31 |

The small-profile conservation mutation suppresses a physical slot release for an odd retired cell address. It fails `a_cell_conservation`. The ordering mutation selects the odd-class successor while the active owner still has unread cells. It fails `a_issue_order`. Both disposable overlays reached the intended assertion at both latencies. The even-address and even-class legal neighbors pass depth-18 BMC with their respective overlays. The unmutated ownership covers reach retirement and active issue with a populated successor under those legal conditions. [Mutation manifests and counterexamples](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334#artifacts)

The workflow makes the small unbounded result mandatory and the primary bound explicit. Exploratory bounds and the previous inconclusive induction and PDR attempts retain their archived identities. The final gate requires successful campaign jobs, matching candidate and DV hashes, all 12 native reports and zero lost or unexplained native points. Gate checks rejected failed and skipped job states, missing and wrong-revision artifacts, incomplete configuration counts and failing native results. The SBY property selection also rejected a missing required assertion.

### Final pooled reset and reuse

Both latencies reached a bound successor and sampled its first read before reset. The directed case checks lane 1 in small and lanes 1, 2 and 3 in primary. The production allocator supplied descriptor 1 and first cell 3 before and after every reset. The reused frame has the same tag and a different payload. The live scoreboard checks cancellation, fresh data, retirement and recovery of every pool credit. All 26 original falling successor queue-ID points were hit, and the four affected campaigns retained every frozen native hit. [Pooled stimulus and independent native recounts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334#artifacts)

| Profile | RAM latency | Nonzero egresses witnessed | Newly hit | Lost | Unresolved |
| --- | ---: | --- | ---: | ---: | ---: |
| Small | 1 | 1 | 3 | 0 | 0 |
| Small | 2 | 1 | 3 | 0 | 0 |
| Primary | 1 | 1, 2, 3 | 10 | 0 | 0 |
| Primary | 2 | 1, 2, 3 | 10 | 0 | 0 |

The final native review passed across all 12 configurations. The independent runner merges agree for 892 legal databases. Their raw point universes match the frozen catalogs at DV `e82288a`. Every adjusted line, branch, expression and directional toggle obligation is covered. The native artifact retains the per-configuration raw and adjusted counts, input database digests, and correspondence. [Final native artifact](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334/artifacts/16672372375)

## Merged-source identity and coverage comparison

The original qualification base is `1e0c331fd7c06b16b67610224677073195ea347c`. The PR #50 merge `50ee82b300e82448542d459667f6fb5a5237a162` has that base as its first parent and the qualified RTL `582ba3cae05fa85efcd0ade827d56ef567bd11d2` as its second parent. Both commits have complete tree `227b9f9b6c842b83692a9e1a7961455832df1efc` and production subtree `8dd23f3fa0f9fb73713b9aec7828a8efe0d3abe5`. Main was at the merge when DV was updated, and its required push checks passed. [Main-push CI](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49105757292)

The merged-source registration pins the original candidate, its actual merge and both native baselines. The runner verifies the merge ancestry, validates the production subtree of the DV and main revisions and independently checks each build input against its owning commit. The native review permits the registered cross-commit pair only with complete archived native catalogs. It validates the production source and header digests, registered DV fixture inputs, both effective trees, the instrumented build command, coverage filters, locked Verilator and UVM inputs, configuration and exact native point keys. The pre-merge qualification and earlier frozen native results retain their original candidate and DV identities. [Pre-merge run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49103475334) · [Frozen baseline](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49093394862)

Merged-source DV `548abafaa76c523b2b6a532ce543a7be98d043a2` ran combined tree `e847e61e977fc8e132ace0867d5b600e5aa6fbd9`. All 24 matrix jobs, native review and the final qualification gate passed. The 12 native configurations used 892 legal databases. The pre-merge comparison matched every native counter. The frozen comparison gained 26 points, and both comparisons had zero lost or unexplained points. [Hosted merged-source qualification](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49120993094) · [Point-level comparisons](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49120993094/artifacts/16680485204)
