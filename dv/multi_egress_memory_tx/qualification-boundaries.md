# Memory and TX qualification boundaries

## FP-TX proof obligations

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
| Chain and lifetime | The independent caller keeps one or two distinct live descriptors, type-correct frame lengths, disjoint still-live address ranges, and pre-edge-only address reuse. The selected lifetime is a one-time symbolic mark independent of IDs and payload. | The ownership model uses contiguous chains with arbitrary bases and excludes overlap only while cells remain live. General fragmented-chain and pooled publication/lifetime correspondence require additional proof. The production pooled tests exercise fragmented writes and concurrent lookup. |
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

The ownership cover run passed at depth 64. Successor prefetch and reset with outstanding work reached step 5 in every configuration. Prefetched promotion reached step 13 at L=1 or 14 at L=2. Address reuse with the earlier descriptor live and descriptor reuse with the same tag and changed data reached step 14 at L=1 or 15 at L=2. The prior stage-B directed exchange, promotion, link/reuse and reset witnesses and the final stage-C pool witnesses cover the corresponding behaviors in production simulation. General fragmented-chain lifetime composition remains open beyond the contiguous-chain proof model. [Hosted proof artifacts](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49063306602#artifacts)
