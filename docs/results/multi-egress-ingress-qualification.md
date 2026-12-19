# Multi-egress ingress independent qualification

| Qualification | Result | Observed scope |
| --- | --- | --- |
| Identity | PASS | Main includes #55 and #57. The [draft RTL PR](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/56) has a documentation-only follow-up. |
| Pinned main doctor | PASS | Installation, executable identities, compiler and both solvers. |
| Small/L=1 storage length sweep | PASS | 133 legal lengths. All 133 reached egress through the production store. |
| Small/L=1 storage mixed, seed 17 | FAIL | Independent `WRITE_GRANT` on edge 135 after an earlier abort/write collision. [RTL finding and public reproducer](../bugs.md#ingress-stage-tail-rewinds-a-prefix-that-committed-on-the-abort-edge) |
| Small/L=1 abort overlap and legal neighbor | FAIL / PASS | Two-frame overlap stopped on edge 24 at `WRITE_GRANT`. The first-beat-abort neighbor delivered its successor after 30 checked observations. |
| Ingress-control BMC | FAIL | Small/L=1 at depth 18. Bitwuzla reached the empty-stage pointer assertion at step 15. |
| Production qualification | HOLD | The RTL finding and the open gates below prevent acceptance. |

## Commands

```sh
rtl=f7a135ede38edb34b040cead6d8fb83d6237243b
make doctor
make multi-egress-ingress-preparation
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --boundary store --profile small --latency 1 --workload length_sweep"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --boundary store --profile small --latency 1 --workload abort_overlap"
make multi-egress-ingress-candidate RUN_ARGS="--candidate-revision $rtl --profile small --latency 1 --formal bmc --property-group control --formal-depth 18 --timeout 180"
```

Run with the selected pinned installation. For a separate installation checkout,
pass its absolute path through `--installation`.

Main `d423a1afe25e6c5e6f821a155f54741eecfd2894`.
RTL PR head `ed48b542fd360cd52765814fbdd56712799a098e`.
The first composed run used DV `dbff1fdd542b4bae093aef0a5801f83dc55b52fd`
and effective tree `1ba3c9d67169dd374050aa069d4b800bd0ccb2d9`.
The combined checkout records the DV blobs selected on conflicts in
`docs/bugs.md` and the CI selection unit test. The reduced witness used DV
`63558a2a3ddc68680381286a82a26fbbda2554f7` and effective tree
`a23f97ebc21bb0a45abb68b3c2ec9130fd436bad`.

## Open items

- RTL must repair the staging tail update on #56. Independently rerun the
  overlap, its legal neighbor and the original seed on the repaired identity.
- DV must validate standalone and real-pool binding, close the remaining directed and
  random matrix, exact replay, performance and functional/native coverage.
- Detector mutation qualification and production-bound formal proof are open.
- Hosted selection, execution and artifact review are open.
