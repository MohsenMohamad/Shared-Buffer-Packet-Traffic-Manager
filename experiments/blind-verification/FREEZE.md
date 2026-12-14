# Blind result freeze

The experiment used baseline `1280fdd9053042a17be99af4b781fbba963d332a` and the 110-mutant
measurement population `b186bbcf2d89ef40b97cd9fd65001795f6db79d7`. The measurement runner and
workflow used commit `7418f9dbf4ab3b47f095bc33a3f753c3ad59ab84`. This commit records the result identities
before inspection of any measurement patch, description or source-bearing
diagnostic. The holdout remained unread.

| Identity | SHA-256 |
| --- | --- |
| Protocol and runner | `d0da11174224be92b1cb23126e82c1b0ea221cb5216f405324156a788ffe23c6` |
| `frozen-outcomes.csv` | `f70952b77b9572e11d6049b27f4c892cdf8c93e9245fbc8b24bc6847238b99b0` |
| `frozen-outcomes.json` | `70f66f91d94601553ab68e79598c3165e2805c3d1244e214db8dc42fb04a5357` |

Simulation configuration records by status (1298 planned) were DETECTED 973, INCOMPLETE 13, NOT_APPLICABLE 190, PASS 122.
Formal groups across 3 eligible mutants (183 planned) were DETECTED 2, NOT_APPLICABLE 103, PASS 78.
The table includes 1 full-scope incomparable mutant verdicts and
74 checker trials censored by embedded RTL assertions. Each row includes
the simulation and formal status counts. The opaque run artifacts preserve
configuration-level identities, unattributed outcomes and stopped trials.

The freeze archive contains the complete opaque table and the matched and
full-scope cross-tabulations. Per-configuration opaque artifacts preserve the
effective source tree and evidence digests. Private run artifacts retain logs
and traces. Reused records point to the preceding run and record digest.
Hosted result and detailed artifacts have 14-day retention.

[Frozen result archive](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49186780361/artifacts/16710166076) · [Final measurement run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49186780361) · [Recovery and formal evidence](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49181381292) · [First full simulation run](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/actions/runs/49145542561)
