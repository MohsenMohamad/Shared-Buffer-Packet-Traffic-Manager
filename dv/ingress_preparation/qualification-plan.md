# TM20 production qualification plan

The evidence boundary remains the committed TM18 freeze. Production
binding, execution, mutation results and proofs are NOT_RUN.

| Property | Assumptions | Invariant and non-vacuous cover |
| --- | --- | --- |
| FP-ALLOC | One accepted write per edge. Width-correct physical lanes. Every return identifies a legal old owner. | Pre-edge free set supplies unique IDs. Cover simultaneous demand, write and five distinct returns on primary. Record low and high return lanes. |
| FP-DESC | Valid admission header service and observable commit destination. No assumed allocation search order. | One live owner per descriptor from reservation through status and retirement. Cover exhaustion and reuse on the edge after a concurrent release. |
| FP-CREDIT | All count updates share one edge contract. Caller return premises are proven at composition. | F = U + R, assigned + F = capacity, and U + sum(held) = capacity. Cover U=0 with a credited staged writer and a reject that cannot use same-edge returned credit. |
| FP-TX | Actual issue, binding, slot capture and offer controls are observed. Fixed-latency read data and no memory address collision. | One reserved slot per issue, delivery only from its due capture, six credits conserved, correct accepted release, and stable stalls. Cover full slots plus due/retire/write, successor promotion, same-edge last-beat hold, and reset with a pending response. |
| Cleanup progress | Active cleanup clock with no assumption of input or sink progress. Include every legal new mark. | Each pending grant meets its interval. Reclaim each assigned cell once, keep credit until completion, and meet original deadline under legal deferral. Cover zero, one and multiple written cells, all simultaneous marks, and safe isolated deferral. |

Bind separately to the RX caller fixture, RX plus resource pools, and
composed RX, Memory/TX and downstream sink. In composition check actual
returned IDs, words, feedback, committed memory writes and both link
lookups. Run memory-connected harnesses for primary and small at L=1 and
L=2. Isolate fairness assumptions to eventual-drain tasks. Use covers
before crediting a bounded or unbounded proof. Record mode, bound,
induction outcome and cover reachability for each configuration.

## Future independent mutations

| Targeted change | Trigger and first expected distinction |
| --- | --- |
| Prefix bypass or wrong cursor | Later rank reuses unavailable old resource or chooses wrong first candidate. Check a same-edge return and its next-edge legal reuse neighbor. |
| Credit lost or released early | Commit abort cell reclaim without completion, and align retirement on all physical lanes. Compare settled totals, while requiring legal retention until the completion edge. |
| Byte or route corruption | Change one valid final byte, append ID, or response slot. Compare capture-derived bytes and actual destinations at the first affected commit. |
| Wrong readiness, offer or reset gating | Omit the first eligible offer or capture stale due data after reset. Require a stable hold neighbor and a new epoch with the same IDs and changed data. |
| Deferral beyond the guaranteed bound | Delay a fully contended zero-cell owner. Require legal isolated defer and immediate neighbors, and check first detectable cleanup obligations. |
| Bypassed status, invalid claim or missing return | Force an actual unauthorized side effect against an unreleased owner, then run the unmodified overlap and negotiated drain. |

Use exact source identity and one control or payload perturbation per
mutation. Preserve the clean trace, mutated trace, first live alarm and
edge. Crashes, timeouts, unrelated assertions and unreached triggers give
no qualification credit.
