# Payload memory and TX candidate

| Check | Result |
| --- | --- |
| Doctor, repository, light, ABI layout, repository lint | PASS |
| Production Verilator and Slang | PASS, both profiles and latencies |
| Small designer smoke | PASS, both variants and modes, seeds 17, 31 and 53, exact seed-17 replay, and two assertion probes with legal neighbors |
| Always-ready service | Small delivered 811 of 811 edges per egress. Primary flat delivered 384 of 384 edges per egress. |
| Independent memory/TX candidate | NOT_RUN, production adapter unbound |

| 10 ns R01 profile | Payload bits | Mapped area (µm²) | TX and links above scheduler + queues (µm²) | Worst setup slack (ns) |
| --- | ---: | ---: | ---: | ---: |
| Small flat, 1 edge | 8,192 | 146,232 | 50,693 | +4.721 |
| Small banked, 2 edges | 8,192 | 151,860 | 50,803 | +4.732 |
| Primary flat, 1 assumed edge | 524,288 | 542,380 | 206,628 | +4.547 |
| Primary banked, 2 assumed edges | 524,288 | 545,826 | 210,075 | +4.546 |

Small includes the mapped payload arrays. The primary area and setup checks cover the standard-cell controller, scheduler, queues, link store, TX and external SRAM interface. The prepared Nangate45 Liberty is the OpenROAD-flow-scripts typical library, 1.10 V and 25 °C, pinned in [dependencies.json](../../tools/dependencies.json). Capacitance, transition and fanout are not repaired at trial-map stage. Hold is pre-CTS, not evaluated.

| Setup path and endpoints | Small flat | Small banked | Primary flat | Primary banked |
| --- | --- | --- | --- | --- |
| Overall setup | +4.721 ns, `port_config[36]` → `binding[0]` | +4.732 ns, `port_config[77]` → `binding[52]` | +4.547 ns, `port_config[36]` → `binding[0]` | +4.546 ns, `port_config[36]` → `binding[0]` |
| Read address through link mux to next address | +8.369 ns, `_116057_/Q` → `_125043_/D` | +8.442 ns, `_117638_/Q` → `_127734_/D` | +7.831 ns, `_452499_/Q` → `_438841_/D` | +7.823 ns, `_451595_/Q` → `_438849_/D` |
| Slot payload to egress data | +7.499 ns, `_125116_/Q` → `egress[111]` | +7.499 ns, `_127859_/Q` → `egress[111]` | +7.499 ns, `_487303_/Q` → `egress[228]` | +7.499 ns, `_487316_/Q` → `egress[228]` |
| Slot state to egress valid | +7.509 ns, `_109605_/Q` → `egress[112]` | +7.509 ns, `_113106_/Q` → `egress[112]` | +7.509 ns, `_452383_/Q` → `egress[114]` | +7.509 ns, `_452398_/Q` → `egress[114]` |
| Active owner to egress metadata | +7.634 ns, `_112642_/Q` → `egress[134]` | +7.634 ns, `_113647_/Q` → `egress[134]` | +7.634 ns, `_451598_/Q` → `egress[136]` | +7.634 ns, `_451613_/Q` → `egress[136]` |
| Winner address to RAM | +8.433 ns, `_116057_/Q` → `_124897_/D` | +8.507 ns, `_117638_/Q` → `_127598_/D` | +6.413 ns, `_452499_/Q` → `ram_read[0]` | +6.434 ns, `_451595_/Q` → `ram_read[0]` |
| Bank row output to selected RAM output | — | +9.725 ns, `_122680_/Q` → `_110219_/D` | — | — |
| RAM data to slot write | +9.666 ns, `_108569_/Q` → `_115480_/D` | +9.668 ns, `_110639_/Q` → `_117029_/D` | +7.731 ns, `external_ram_data[510]` → `_453118_/D` | +7.731 ns, `external_ram_data[510]` → `_453047_/D` |
| Slot credit to read enable | +7.321 ns, `_109605_/Q` → `ram_read[4]` | +7.278 ns, `_113106_/Q` → `ram_read[4]` | +7.432 ns, `_443371_/Q` → `ram_read[10]` | +7.432 ns, `_443379_/Q` → `ram_read[10]` |
| Ready to frame-slot promotion | +7.555 ns, `egress_ready[0]` → `_124999_/D` | +7.555 ns, `egress_ready[0]` → `_127686_/D` | +7.551 ns, `egress_ready[0]` → `_487155_/D` | +7.551 ns, `egress_ready[0]` → `_487165_/D` |
| Ready to physical return presence | +5.704 ns, `egress_ready[1]` → `tx_present[1]` | +5.704 ns, `egress_ready[1]` → `tx_present[1]` | +5.670 ns, `egress_ready[1]` → `tx_present[1]` | +5.670 ns, `egress_ready[1]` → `tx_present[1]` |

The PR links the sampled edge records, timing reports and exact-source CI results.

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
