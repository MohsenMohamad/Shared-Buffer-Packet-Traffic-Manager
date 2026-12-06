# Original queue candidate with enriched records

| Profile | Checks | Result | Setup / hold (ns) | Area (µm²) |
| --- | --- | --- | ---: | ---: |
| Primary | Scoped lint and designer SV/UVM | PASS | — | — |
| Small | Scoped lint and designer SV/UVM | PASS | — | — |
| Primary | R01 queue and binding consumer | FAIL (hold, capacitance) | +6.23983 / −0.00873 | 762,239.49 |
| Small | R01 queue and binding consumer | FAIL (hold) | +6.67697 / −0.00873 | 32,117.37 |

Doctor, repository and ABI checks passed. Both profiles ran seeds 17, 31
and 53, exact seed-17 replay, a legal neighbor and ten intended detections.

## Commands

```sh
export CXX=g++-14
source .tools/activate.sh
make doctor
make repo-check
python3 tools/check_light.py
git diff --check origin/main...HEAD
make multi-egress-declarations
make multi-egress-queues-candidate
python3 tools/queue_control_sta.py --point head-cached --jobs 2 \
  --sta-timeout 900 --output .build/tm09/tm04-reference
for p in small primary; do
  python3 dv/designer/multi_egress_queues.py --profile "$p" --jobs 1
  python3 dv/designer/multi_egress_queues_sta.py --profile "$p" \
    --reference ".build/tm09/tm04-reference/$p-head-cached"
done
```

## Timing comparison

The [R01 reference](../../experiments/queue-control/reference.sdc) uses an
ideal 10 ns clock, 0.10 ns uncertainty, 0.2/2.0 ns data I/O delays, 0.05 ns
slew and 10 fF loads. Both maps use default ABC and Nangate45 typical
at 1.10 V and 25 °C.
The [TM04 fixture](../../experiments/queue-control/queue_head.sv) and
[candidate consumer](../../experiments/multi-egress-queues/tm_queue_timing.sv)
use packet RR and a binding register. The candidate adds queue depths,
full frame identity, profile-width cell counts and one link bank per egress.

| Path | Primary TM04 → candidate | Small TM04 → candidate |
| --- | ---: | ---: |
| Successor to head | 13 / +9.20587 → 16 / +9.18698 | 10 / +9.34670 → 8 / +9.40947 |
| Link through metadata to cache | 22 / +8.97114 → 22 / +8.98667 | 10 / +9.32603 → 10 / +9.32944 |
| Head address through refill | 25 / +8.82998 → 24 / +8.77247 | 12 / +9.20038 → 13 / +9.16593 |
| Metadata to cache | 9 / +9.47920 → 9 / +9.42069 | 5 / +9.55266 → 5 / +9.56360 |
| Cache to binding | 21 / +8.78813 → 25 / +8.56314 | 21 / +8.79775 → 23 / +8.73117 |

Timing cells show logic levels / worst setup slack in ns.

- TM04 primary setup/hold was +6.26235/+0.00432 ns at 459,461.80 µm².
- TM04 small setup/hold was +6.65898/+0.00397 ns at 20,536.26 µm².

| Profile | Slew slack (ns) | Capacitance slack (fF) | Clock / reset / data fanout |
| --- | ---: | ---: | ---: |
| Primary | +0.06352 | −1.05231 | 59,999 / 1,216 / 10 |
| Small | +0.07765 | +0.98683 | 3,267 / 452 / 10 |

Fanout counts are cell sink pins. The reference leaves the limit
unspecified. Both hold misses are local depth feedback. Run manifests
retain exact setup, hold, reset and load pins.

## Open items

- Both profiles miss reference reset removal by 0.14368 ns. The modeled
  reset root window is 0.34368–7.71576 ns primary
  and 0.34368–7.75346 ns small.
- Composed timing and physical reset remain open under
  [Decision 0010](../decisions/0010-multi-egress-queue-control.md).
- The independent command reports `NOT_RUN` on both profiles. TM10 owns
  observation binding and qualification. See the
  [queue handoff](../implementation/notes/queue-interface.md).
- The [compact queue candidate](compact-queue-candidate.md) reports the
  implementation under the merged queue record contract.
