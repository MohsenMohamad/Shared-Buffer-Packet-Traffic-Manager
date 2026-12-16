# Independent ingress preparation

**HOLD.** This draft contains the frozen ingress oracle, a sealed UVM
fixture bench and checks for sampled component observations. Production
binding and execution are NOT_RUN. See [freeze](freeze.md) for the
witnesses and plan and [projection](projection.json) for the exact inputs.

## Run in the reviewed projection

From the root of the isolated projection after the scoped doctor passes:

```sh
python3 dv/ingress_preparation/run_fixture.py fixture
python3 dv/ingress_preparation/run_fixture.py fixture --profile 1 --scenario defer
python3 dv/ingress_preparation/run_fixture.py candidate --candidate-revision "$rtl"
```

The fixture command builds UVM, the projected constants and types, and the
explicit ingress DV list. Logs and samples go under `.build/runs`. The SV
sampler, oracle and checked-bin subscriber own fixture results. The standalone
candidate command exits 64 with NOT_RUN until a production binding exists.
The boundary names `make multi-egress-ingress-preparation` and
`make multi-egress-ingress-candidate` still require approved runner and Make
integration sections.

This draft exercises selected directed witnesses and detector faults.
The continuous workloads, full coverage matrix, composed TX observations,
the complete signal-level agent set and hosted projection execution remain
open. See [execution record](execution.md) for measured scope and identities.
