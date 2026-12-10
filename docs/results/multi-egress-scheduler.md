# Multi-egress scheduler candidate

| Check | Primary | Small |
| --- | --- | --- |
| Doctor, repository, light, ABI, Verilator `-Wall` and Slang | PASS | PASS |
| Directed SV/UVM, three 1,024-active-edge seeds and exact seed-17 replay | PASS | PASS |
| Slot and visit detector qualification, assertion probes and legal neighbors | PASS | PASS |
| Always-ready RR windows / eligible / dispatches / bubbles, before and after | 380 / 320 / 320 / 0 | 108 / 86 / 86 / 0 |
| Independent candidate | NOT_RUN, adapter unbound | NOT_RUN, adapter unbound |

| Profile / fixture | Registers | Area (µm²) | Setup (ns) | Hold (ns) | Slew (ns) | Cap (fF) | Data fanout |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Primary, Scheduler | 1,499 → 1,503 | 33,784.394 → 33,927.236 | 4.74677 → 4.77308 | 0.00654 → 0.00654 | 0.12329 → 0.11017 | 24.96649 → 22.13274 | 10 → 10 |
| Primary, Scheduler + cached queues | 25,883 → 25,887 | 330,823.934 → 333,072.698 | 4.54084 → 4.56975 | −0.00935 → −0.00935 | 0.12826 → 0.12826 | 10.73116 → 10.73116 | 10 → 10 |
| Small, Scheduler | 665 → 667 | 15,645.854 → 15,657.824 | 4.76492 → 4.79741 | 0.00655 → 0.00655 | 0.10622 → 0.10648 | 21.28028 → 21.33641 | 10 → 10 |
| Small, Scheduler + cached queues | 1,521 → 1,523 | 23,866.318 → 23,891.322 | 4.90311 → 4.89015 | −0.00935 → −0.00935 | 0.15453 → 0.15453 | 13.49835 → 13.49835 | 10 → 10 |

| Profile / fixture | Head/token → select/bind | Cursor → position | Current-valid → position | Visit/deficit feedback | Append/depth → visit | Debit/refill |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Primary, Scheduler | 6.52982 → 6.55614 | 8.46787 → 8.45992 | — → 9.59923 | 8.33950 → 8.39737 | 7.24788 → 7.24788 | 5.90041 → 5.90310 |
| Primary, Scheduler + cached queues | 8.25130 → 8.27385 | 8.29935 → 8.28094 | — → 9.59912 | 8.28035 → 8.30178 | 7.29382 → 7.29409 | 5.90857 → 5.93672 |
| Small, Scheduler | 6.54797 → 6.58046 | 8.53289 → 8.53859 | — → 9.59919 | 8.35335 → 8.41317 | 7.30173 → 7.28676 | 5.91703 → 5.93568 |
| Small, Scheduler + cached queues | 8.45262 → 8.44732 | 8.52540 → 8.46996 | — → 9.59910 | 8.34394 → 8.35681 | 7.38293 → 7.38324 | 6.10872 → 6.12683 |

All pairs read original → repaired. Focused entries report setup slack in ns.
Both maps use Nangate45 typical, the locked short ABC recipe and the 10 ns
reference SDC with 0.10 ns uncertainty, 0.2/2.0 ns I/O delays, 0.05 ns input
transition and 10 fF output load. Fanout is unconstrained.

The small class-3 witness reaches a blocked 192-byte head with 26 tokens.
The original cursor moves 0 → 1 and binds class 1 first. The repair holds 0
across three blocked opportunities and binds classes 0, 1 in order. The
class-2 neighbor holds 3 and binds 0, 1 on both revisions.

The open bitmap records saved visits. The registered `current_valid` bit
qualifies the cursor's current visit. A park clears that qualification unless
the same-edge examination retains a peer. Closed visits can retain deficit.
The per-egress `visits.current_valid` and `visits.new_park` nodes expose actual
state and controls. A simultaneous sole-owner retirement and binding directly
replaces the active slot.

## Commands

```sh
make doctor repo-check multi-egress-declarations lint
python3 tools/check_repository.py
python3 tools/check_light.py
make multi-egress-scheduler-candidate
source .tools/activate.sh
python3 dv/designer/scheduler_park_witness.py --profile small --original
for profile in primary small; do
  python3 dv/designer/scheduler_park_witness.py --profile "$profile"
  python3 dv/designer/multi_egress_scheduler.py --profile "$profile" --jobs 2
  python3 dv/designer/multi_egress_scheduler_sta.py --profile "$profile" --measure-only
  python3 dv/designer/multi_egress_scheduler_sta.py --profile "$profile" --original \
    --fixture scheduler --fixture scheduler-queue --measure-only
done
```

## Open items

- Composed hold remains −0.00935 ns on queue-depth QN-to-mux feedback.
  The original NOR4 load overruns persist at 0.25986 fF in primary and
  3.02705 fF in small. The repair adds one register per egress with no new
  violations. The primary composed area rises 0.68% after remapping.
- Reset release, distribution and composed timing remain open.
- Independent scheduler qualification awaits its production adapter.
