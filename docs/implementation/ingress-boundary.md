# Ingress boundary for TM18–TM20

[Decision 0013](../decisions/0013-ingress-edges.md) accepts A–C.
The [edge and connection contract](../spec/ingress.md) defines behavior.
Use the [public projection](#tm18-public-projection) for TM18.
Use the [separate RTL handoff](ingress-handoff.md) for TM19.

## Qualification responsibilities

Component means RX with explicit legal callers. Supply old counts, distinct
free ranks, same-edge allocation responses, independent link data, legal TX
returns, an always-consuming queue and validated policy. Model only missing
neighbors. Composed means replace those assumptions with the production
pooled path, actual queue, scheduler, links, TX and both matching stores.
Check both sides of each connection, including implicit returns and
settled ownership. Later owners close system gates with real control and
reset release. TM18 prepares expectations. TM20 checks production behavior.

| Requirements | Component | Composed or later owner |
| --- | --- | --- |
| IF-01, IF-02, IF-03 | Ready, independent registered capture and actual pops, source holds, gaps, first metadata | Composed stream stalls, repeated metadata and tags, useful bytes through retirement |
| IF-04, IF-05, IF-06 | Compact publication, raw adapter, capture association, ordered status through reuse | Composed passive binding, physical destinations, memory timing, feedback, cancellation and returns. DV owns identity throughout. |
| LEN-01, LEN-02, LEN-03 | Raw route and length, beat count, lane order, final keep, exact reservation and partial cells | Composed written and delivered bytes, maximum geometry |
| ADM-01, ADM-02, ADM-07 | Whole grant, rotated prefix, rank holes, cursor hold and advance | Composed old-free IDs and next-edge visibility with every return lane |
| ADM-03, ADM-04, ADM-05, ADM-06 | Static and dynamic arithmetic, minima, rounding, impossibility, precedence and one-shot DROP | Composed H and U feedback with concurrent returns. Later CSR owns policy programming. |
| MEM-01, MEM-02, MEM-06 | Owner lifetime, old reservation use, physical versus credit release | Composed pool counts, distinct allocations and simultaneous returns including cleanup |
| MEM-03, MEM-05 | Accepted writes, append, first and last addresses, abort traversal | Composed distinct 1R1W, concurrent append and both independent lookups |
| MEM-04, MEM-07, MEM-08, MEM-09 | No isolated RX read guarantee | Composed fixed latency, six slots, read rotation, first eligible TX offer and holds |
| Q-01, Q-02, Q-03, Q-04 | Ordered finals and next-edge publication | Composed actual append, old-head dispatch, merged FIFO and bitmap, binding order |
| FMT-01, FMT-02, FMT-03, FMT-04, FMT-06 | First and suffix errors, scoped invalidation, resynchronization, status order, cleanup deadlines | Composed link traversal, reuse and credit release under contention |
| FMT-05 | Legal caller premise | Composed accepted cell-final and frame-final returns |
| RST-01, RST-02 | Asynchronous local cancellation, initialization and restart | Composed stale RAM/slot isolation. Later wrapper owns raw assertion, release and physical timing. |
| CSR-06 | Pre-publication H and original ECN | Composed mark and byte preservation. Later CSR owns enabling and thresholds. |
| PAR-01 | Both geometries and invalid selectors | Composed primary/small × L=1/2, matching flat/banked stores and RAM substitution |
| PERF-01, PERF-02 | Service capacity and arbitration obligations | Composed workloads and accounting. Later system integration repeats the balanced gate and measures other traffic separately. |
| PERF-03 | RTL owner measures component paths | Later integration measures matched mapped paths, reset and storage with explicit RAM assumptions |
| FP-ALLOC | Prove legal allocation requests and return ownership | Compose pool free-set, population, invalid return and concurrent reuse obligations |
| FP-DESC | Prove grant association and unique live ownership through publication or abort | Compose uniqueness through queue, TX and cleanup, including simultaneous release |
| FP-CREDIT | Prove prefix arithmetic, no overbooking and exact abort release | Compose U+sum(H)=N_CELL, F=U+reserved_free and physical conservation across merged deltas |

Preserve arbitrary legal stalls, malformed inputs and reset in safety
claims. Prove bounded cleanup independently of source and sink progress.
Separate drain fairness from safety. Identify each abstraction and caller
assumption and discharge it in composition. Require reachable covers for
full capacity, concurrent grants and returns, abort recovery and reset.
Keep unbounded, bounded, reachability and inconclusive results distinct.
TM18 must cover the [ingress observation obligations](../spec/verification.md#ingress-observation),
including both [cleanup witnesses](../spec/ingress.md#cleanup-witnesses).
Distinguish mandatory service from optional exchanges, prefix cancellation
from commitment and immediate completion from safe one-grant deferral.
Require the effects of the choice actually made. Qualify all alternatives
at component level without requiring one implementation to exercise them
all. Count a structural case as reached in production only with trace or
cover evidence from that composition.

## Execution boundary

Reserve these names in the existing Make and `tools/run.py` interface.
They are **future registrations**, with separate source lists and handlers.

```sh
make multi-egress-ingress-preparation
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl"
```

The first selects public declarations and independent preparation only.
Freeze and commit independent expectations, required observations and
coverage before any reuse audit. Keep hardware results NOT_RUN. The second
requires a full candidate commit and production binding. An unbound
candidate is nonzero NOT_RUN. Missing commands, tools, tests, completion
or identity cannot pass. Use the existing evidence and failure policy.

TM20 records full RTL and DV commits, isolated combined tree and any
resolution or dirty patch, source and transitive header digests, parameters,
registrations, commands, tools and constraints. Require hosted qualification
of that candidate, at least three deterministic seeds per applicable
profile plus replay, observed coverage, proof scope and shutdown accounting.
Compare actual merged sources and rerun affected checks on change.
Record exact merged-source and hosted confirmation separately. No component
run alone closes integrated timing or hardware acceptance.

## TM18 public projection

Use this section as an extraction manifest, before any repository discovery.
A trusted exporter pins one approved main revision by ref metadata. For each
exact path check `git rev-parse "$revision:$path"` against the complete Git
blob ID below **before** extracting the inclusive one-based lines in order.
Keep original line endings. Export only those bytes into a fresh isolated
tree without original Git history. Record the pinned revision, selected
ranges and SHA-256 of each extracted input. Withhold any mismatch until
the contract owner revalidates it. No implicit glob, include or link grants
additional access. The mapping and execution sections above are public
instructions. The decision record and RTL handoff are outside the inputs.

| Public input | Allowed lines | Reviewed Git blob ID |
| --- | --- | --- |
| `docs/spec/ingress.md` | all | `3065cf0b533cb8e6066acfd03063183e75ffc5d4` |
| `docs/spec/multi-egress-traffic-manager.md` | 1-9,15-364,367-377,384-432 | `19cc93929718737db14ac622ae4b18c9704e3287` |
| `docs/spec/multi-egress-interfaces.md` | 1-75,83-193,209-226,234-245 | `0fff3c4a1caa6038193a83cfbce2185079b5adb0` |
| `docs/spec/payload-memory.md` | all | `4cfd112fb6eade4e83e29c90dd23d6ef2edb3b87` |
| `docs/spec/verification.md` | 1-145,152-175,185-186,188-192 | `2d018c81986ba7e2c6fa3fb8703b07d6fcafe879` |
| `docs/spec/formal.md` | 1-69,87-91 | `c0b91fbe605107ec2e1cf01330c114f31a27d649` |
| `docs/spec/reset-timing.md` | 1-55 | `f73cc5fce1f3a68350f80e2ec8c0afb665fc23d6` |
| `docs/spec/implementation.md` | 1-26 | `eabab80f76cf34918607eff56a4bc8edb552a696` |
| `docs/spec/automation.md` | 1-18,41-45,62-100 | `e05632b0f65447d98b1ddefeae4607dcf01f9586` |
| `verification/requirements.json` | all | `c7d7d0d37f7ee23e8c2edae8245640c2250a8963` |

Use the traffic workloads directly, including the independent generator,
window and drain accounting. No study or historical replay is an input.
Read module headers as signatures only, ending at the port-list terminator.
Compile only the projected constants, types and required declaration
headers. The geometry slice ends with macro cleanup. Never resolve an
include against an original module or fixture tree.

| Public input | Allowed lines | Reviewed Git blob ID |
| --- | --- | --- |
| `rtl/include/multi_egress/tm_multi_fixed.sv` | 1-28,35-65 | `4cee07b3c7d87b81e667ee4d79e61ebdaabde611` |
| `rtl/include/multi_egress/tm_multi_parameters.svh` | all | `c4ab5a5fcdf9ea71a346f0d4b103a7d597dcac5a` |
| `rtl/include/multi_egress/tm_multi_types.svh` | 1-27,184 | `13ebb8c819090ecc7d9d42577fe458e735ba080d` |
| `rtl/include/multi_egress/tm_multi_queue_types.svh` | all | `f307ef2339eff496eb8008e47b8610d67a4b86de` |
| `rtl/include/multi_egress/tm_scheduler_types.svh` | all | `32255fdf5fb8398bc3092e574045919a1ed3be82` |
| `rtl/include/multi_egress/tm_payload_ports.svh` | all | `256082c6b65cc3fd180894807413eb32f353f3f3` |
| `rtl/include/multi_egress/tm_payload_types.svh` | 1-6,9-49 | `5d39ac12b8bc6af752d8fab2e5769fdb6f24a64e` |
| `rtl/multi_egress/tm_memory_tx_pkg.sv` | all | `7dcac841844554246476628af141f6b2a7f1f9bd` |
| `rtl/multi_egress/tm_scheduler_pkg.sv` | all | `5854eba01f5b9bc62ec499ddce4910b51a8bcc34` |
| `rtl/multi_egress/tm_queue_pkg.sv` | all | `4f354839188c23a093e5763712f8b24425ff4102` |
| `rtl/multi_egress/tm_resource_pools.sv` | 2-39 | `edaa25e0d3b0ed036f52e44a12309f84728ea63d` |
| `rtl/multi_egress/tm_memory_tx_pooled.sv` | 3-51 | `5210c28ff23e515be89fc4b47de00e99a63db6a2` |
| `rtl/multi_egress/tm_memory_tx_system.sv` | 3-43 | `16f5375e7a4ea9b46fe00c1495f0c603d49aabbb` |
| `rtl/multi_egress/tm_scheduler.sv` | 2-37 | `e97457e5a0c4d8a412068ae74cdb99eed1bdcaf7` |

### Preflight isolation

Keep operating guidance and tooling separate from the requirements.
Apply the role rules before any read. For main preflight obtain only
revision and check metadata from the trusted full-checkout gate. Do not
run repository discovery, broad diffs, the unscoped runner or doctor in
that checkout during preparation. Its provenance hashes tracked and
untracked files and startup imports unrelated fixture checks.

| Public input | Allowed lines | Reviewed Git blob ID |
| --- | --- | --- |
| `AGENTS.md` | all | `ed0733a6da57ae6da94e38f23008c32af6f29851` |
| `dv/AGENTS.md` | all | `9cbe2bbe186ae169492e350923f46e7f99231732` |
| `formal/AGENTS.md` | all | `c4c3ecd253d5a6f3a961c100ef02e042821990f4` |
| `tools/AGENTS.md` | all | `51d106d4d0e1a5deecbaef9121e3a01bcc65ddf5` |
| `.gitignore` | all | `232f2f88614d645c45a709e58544ad6baf47fc89` |
| `tools/doctor.py` | all | `154887594072e3eac341cd72c2f5a5731eaa689e` |
| `tools/evidence.py` | all | `7d28d83ee3d5083a1e7f11c5a031cd4b45be2779` |
| `tools/failure_capture.py` | all | `0271922afb24ad09d84d65ee57cb6f42407e1a0b` |
| `tools/setup_toolchain.py` | all | `89a18f18241ce9fc9a45a9b324d775b8d295cd03` |
| `tools/dependencies.json` | all | `94bb3df435b6f4ef314e369f3b91575a37b9cde4` |
| `tools/packages.lock.json` | all | `96298dcfde31ad592ae103a362f3be238657a1d4` |

Use a clean projection-only Git index for provenance and failure capture.
For scoped validation use the unchanged `tools/doctor.py` function
`qualify` with an `evidence.Run` in that tree and require successful
`Run.finish()`. The module entry point imports the broader runner.
Supply only the pinned installed tool environment, setup stamp, locked
archives, UVM and Liberty inputs required by doctor. Verify resolved paths,
including imports, headers and symlinks. Keep setup code for recipe
identity only. If isolation or a dependency cannot be validated, record
the blocked gate and withhold native execution. Never weaken doctor.

Exclude unlisted sources, private verification, retained checks, results,
reports, history, discussion, build caches and source lists. Record any
unexpected exposure relative to freeze. Validate any additional tooling
and transitive reads before granting access. Keep broader repository
checks in trusted CI outside the expectation workspace.
