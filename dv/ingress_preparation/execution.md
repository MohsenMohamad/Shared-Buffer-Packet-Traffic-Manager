# TM18 execution record

**HOLD.** Scoped doctor, the local component campaign, exact replay, and
selected directed storage fixtures passed. Production execution, binding,
DUT coverage and formal proof results remain NOT_RUN.

## Component campaign

Each row has eight seeds (17, 31, 53, 71, 97, 131, 193, 257) and complete
drain. Cold seed-17 replay passed for each row in live SV. Counts below
exclude replay. Peak is reserved-free cells and resets include startup.

| Profile | Workload | RUN edges per seed | Frames | Grants | Rejects | Aborts | Peak | Resets |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Primary | mixed | 4,200–4,302 | 1,806 | 1,806 | 0 | 109 | 93 | 8 |
| Primary | scarcity | 5,009–5,109 | 1,806 | 1,782 | 24 | 107 | 93 | 8 |
| Primary | malformed | 4,199–4,288 | 2,104 | 1,975 | 129 | 1,357 | 87 | 8 |
| Primary | contention | 4,200–4,302 | 1,806 | 1,806 | 0 | 109 | 93 | 8 |
| Primary | reset_reuse | 4,169–4,314 | 1,823 | 1,823 | 0 | 112 | 82 | 32 |
| Small | mixed | 4,104–4,119 | 4,176 | 3,680 | 496 | 183 | 7 | 8 |
| Small | scarcity | 4,107–4,119 | 4,173 | 1,589 | 2,584 | 78 | 7 | 8 |
| Small | malformed | 4,104–4,126 | 4,613 | 4,327 | 286 | 2,758 | 6 | 8 |
| Small | contention | 4,107–4,119 | 4,174 | 4,174 | 0 | 207 | 7 | 8 |
| Small | reset_reuse | 4,105–4,122 | 4,207 | 4,002 | 201 | 177 | 7 | 32 |

Status reconciliation included 95 canceled statuses on primary and 50 on
small. Results are from run `tm18-fixture-20261216T151948107299Z` at
`448251c79247df31e668f48e8efad2c8acbf2689`.
Summary SHA-256
`c6eb2b95d1e260b95e2bc098b117ea39e91abc91c4725ff5f5af5f5c7c25269c`.

## Directed evidence

The original primary isolated-deferral witness failed at edge 7 with
`CLEANUP_ACTION`. Its immediate neighbor passed. The correction accepts
both forms and checks four competing marks and arrivals that first become
eligible before or after the second grant. See [the bug record](../../docs/bugs.md#independent-ingress-checker-assumed-an-unconditional-full-cleanup-rotation).

The registered campaign checks all legal captured lengths through publication
and status, both old-prefix write choices, and the four primary/small × L=1/2
storage configurations. The storage detector pairs target wrong routing,
omitted eligible final offers and stale capture. The unbound candidate
handler reports NOT_RUN and exits 64, which Make reports as nonzero.

The registered directed run `tm18-fixture-20261216T152858346696Z` at
`66b0fa407cf3ec33863354cd5899db6d5cf7fb1d` passed 72 fixtures and two
builds. The length sweeps checked 1,477 primary and 133 small publications.
Primary checked 39 committed and 39 canceled abort prefixes. Small checked
22 of each. Detector qualification has the prior 37 component cases and
12 storage negatives across the four profile/latency combinations.

| Profile | Directed cross hits | Random-only hits | Combined hits |
| --- | ---: | ---: | ---: |
| Primary | 31 | 138 | 169 |
| Small | 24 | 156 | 180 |

These counts come from positive SV replay of the component traces only.
The earlier local execution record and its traces remain preserved at
`8be2a16357419094e5b819bbcbb69c46f066c6d2` and in the attached projection.

## Source and remaining scope

Main `8405a5b196d5d8ab932d26791fcc757e070aef30`, original freeze
`6abf05aebdeaba6140496a92c2dae546dd1f9d08`, and cleanup correction
`417e0bd1f41adf25c782affdfd6c4f7fa746c5bc`.
The [public inputs](projection.json), [reviewed infrastructure](infrastructure-review.json)
and both coverage refinements pin the permitted boundaries. The registered
runner retains command logs and checked observations under `.build/runs`.
Hosted results use the projection job's artifact source identity. Run
`49834911658` exposed two workflow dependency assertions. The three
targeted workflow regressions passed after updating the expected wiring.

Remaining work includes complete reachable cross denominators and closure,
the rest of the frozen directed witnesses and detector pairs, full
storage-connected workloads and hazard coverage, and the remaining
signal-agent composition. Cleanup deferral uses a reachable-time upper
bound; future resource or staging restrictions can still tighten it.
