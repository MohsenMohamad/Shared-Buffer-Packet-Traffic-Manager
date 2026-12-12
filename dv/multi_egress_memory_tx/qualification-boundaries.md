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

The focused `composed` harness supplies one two-cell frame per lane per reset epoch. It establishes the recorded bounded and reachability results under that traffic model. The slot partition reaches concurrent issue, capture and retirement. The six-occupied-plus-unread coverage requirement applies only to primary. The 65-byte cell/word-boundary alignments `c=e` and `c>e` use the serializer boundary. Slot numbers are implementation-defined within the required lifetime and credit rules.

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

Native line, branch, expression and each toggle direction are scored only for `tm_memory_tx*`, `tm_payload_*`, `tm_cell_links`, `tm_read_arbiter` and `tm_tx_*`. The Verilator filter excludes other production source files. Width limit is 512 bits. Each report retains point type, direction, source location, hierarchy and Verilator expression for every miss. Integration coverage still checks binding, capture, promotion, parallel queue activity, returns, cleanup overlap, allocation and credit merging. [Scheduler qualification](../../docs/results/multi-egress-scheduler-qualification.md) · [Queue qualification](../../docs/results/queue-qualification.md) · [Pool qualification](../../docs/results/TM07-pool-qualification.md)
