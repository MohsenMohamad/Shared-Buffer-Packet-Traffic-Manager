# Compact queue candidate

| Profile | Metadata bits | Mapped registers | Area (µm²) | Setup / hold (ns) | Capacitance slack (fF) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Primary | 186 → 58 | 59,999 → 24,671 | 762,239.49 → 290,077.52 | +6.23983 / −0.00873 → +6.19842 / −0.00935 | −1.05231 → −0.09755 |
| Small | 173 → 45 | 3,267 → 963 | 32,117.37 → 10,767.41 | +6.67697 / −0.00873 → +6.66973 / −0.00935 | +0.98683 → −4.42241 |

Values compare the [original queue](TM09-queue-rtl-candidate.md) with the
compact candidate. Area fell 61.94% in primary and 66.47% in small.
Both profiles meet setup. Both fail hold and capacitance.

## Commands

```sh
export CXX=g++-14
source .tools/activate.sh
make doctor
make repo-check
python3 tools/check_light.py
make multi-egress-declarations
for p in primary small; do
  python3 dv/designer/multi_egress_queues.py --profile "$p" --jobs 2
  python3 dv/designer/multi_egress_queues_sta.py --profile "$p" --measure-only
done
```

## Component checks

- The declaration gate checks both profiles and both latency selectors.
  The compact queue field-order check detects a planted ECN/mark swap.
- Scoped lint and designer SV/UVM passed both profiles. Seeds 17, 31 and 53,
  exact seed-17 replay, a legal neighbor and eleven named detections passed.
- The mapped audit accounts for every register. Descriptor and cache words
  are 58 bits primary and 45 bits small. Every functional binding bit is
  register-driven. Constant coordinates are confined to physical lane IDs.

## Reference timing

The [queue and binding fixture](../../experiments/multi-egress-queues/tm_queue_timing.sv)
captures the compact binding at the same edge. Publication loses 128 input
pins in each profile. Binding loses 128 output pins per egress. The remaining
444 primary and 144 small outputs each retain the 10 fF load.

The [R01 SDC](../../experiments/queue-control/reference.sdc) uses a 10 ns ideal
clock, 0.10 ns uncertainty, 0.2/2.0 ns data I/O delays and 0.05 ns slew.
Both maps use the locked Nangate45 typical Liberty at 1.10 V and 25 °C
and the same default ABC recipe. The hosted job retains the raw maps,
OpenSTA paths, elaborated widths and simulator outputs.

| Path | Primary old → compact | Small old → compact |
| --- | ---: | ---: |
| Successor to head | 16 / +9.18698 → 15 / +9.17657 | 8 / +9.40947 → 6 / +9.44179 |
| Link through metadata to cache | 22 / +8.98667 → 22 / +8.99626 | 10 / +9.32944 → 9 / +9.31939 |
| Head address through refill | 24 / +8.77247 → 27 / +8.80083 | 13 / +9.16593 → 12 / +9.17155 |
| Metadata to cache | 9 / +9.42069 → 9 / +9.46826 | 5 / +9.56360 → 5 / +9.55432 |
| Cache to binding | 25 / +8.56314 → 28 / +8.50777 | 23 / +8.73117 → 22 / +8.82109 |

Path entries show mapped logic levels / worst setup slack in ns.

| Profile | Slew slack (ns) | Clock / reset / data fanout | Reset root window (ns) |
| --- | ---: | ---: | ---: |
| Primary | +0.06352 → +0.07182 | 59,999 / 1,216 / 10 → 24,671 / 704 / 10 | 0.34368–7.71576 → 0.34368–7.70921 |
| Small | +0.07765 → +0.03076 | 3,267 / 452 / 10 → 963 / 196 / 10 | 0.34368–7.75346 → 0.34368–7.77105 |

## Open items

- The inherited depth-feedback hold miss worsened by 0.62 ps in both profiles.
  Primary capacitance improved and still misses. Small capacitance is a new miss.
- Reset recovery/removal remain +7.94904/−0.14368 ns in both profiles.
  Composed timing and physical reset remain open under
  [Decision 0010](../decisions/0010-multi-egress-queue-control.md).
- Independent queue qualification is in [PR #41](https://github.com/MohsenMohamad/Shared-Buffer-Packet-Traffic-Manager/pull/41).
  See the [compact handoff](../implementation/notes/queue-interface.md).
