# Payload memory and TX candidate

| Check | Result |
| --- | --- |
| Doctor, repository, light, ABI layout, repository lint | PASS |
| Production Verilator and Slang | PASS, both profiles and latencies |
| Small designer smoke | PASS, both variants and modes, seeds 17, 31 and 53, exact seed-17 replay, and two assertion probes with legal neighbors |
| Small always-ready service | 811 beats per egress in 811 edges |
| Independent memory/TX candidate | NOT_RUN, production adapter unbound |

| 10 ns R01 profile | Payload bits | Mapped area (µm²) | TX and links above scheduler + queues (µm²) | Worst setup slack (ns) |
| --- | ---: | ---: | ---: | ---: |
| Small flat, 1 edge | 8,192 | 146,232 | 50,693 | +4.721 |
| Small banked, 2 edges | 8,192 | 151,860 | 50,803 | +4.732 |
| Primary flat, 1 assumed edge | 524,288 | Standard cells at SRAM boundary | See PR timing results | See PR timing results |
| Primary banked, 2 assumed edges | 524,288 | Standard cells at SRAM boundary | See PR timing results | See PR timing results |

Small includes the mapped payload arrays. The primary area and setup checks cover the standard-cell controller, scheduler, queues, link store, TX and external SRAM interface. The prepared Nangate45 Liberty is the OpenROAD-flow-scripts typical library, 1.10 V and 25 °C, pinned in [dependencies.json](../../tools/dependencies.json). Capacitance, transition and fanout are not repaired at trial-map stage. Hold is pre-CTS, not evaluated.

The PR links the CI artifacts with mapped start and end pins, per-lane service counts, idle causes and exact-source results.

## Commands

```sh
make doctor
make repo-check
python3 tools/check_repository.py
python3 tools/check_light.py
make multi-egress-declarations
make lint
make multi-egress-memory-tx-candidate
source .tools/activate.sh
for profile in primary small; do
  for latency in 1 2; do
    python3 dv/designer/memory_tx_smoke.py --profile "$profile" --latency "$latency" --jobs 2
    python3 dv/designer/memory_tx_sta.py --profile "$profile" --latency "$latency"
  done
done
```

## Open items

- Independent qualification awaits production binding.
- Primary SRAM macro area and internal timing remain unmeasured.
