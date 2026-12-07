# Multi-egress scheduler candidate

| Check | Primary | Small |
| --- | --- | --- |
| Verilator `-Wall` and Slang | PASS | PASS |
| Directed UVM, slot detector faults and named assertion probes | PASS | PASS |
| Seeds 17, 31, 53 and exact seed-17 replay | PASS, 1,024 active edges per seed | PASS, 1,024 active edges per seed |
| Always-ready RR windows / eligible / dispatches / bubbles | 380 / 320 / 320 / 0 | 108 / 86 / 86 / 0 |
| Independent candidate | NOT_RUN, adapter unbound | NOT_RUN, adapter unbound |

| Reference fixture | Profile | Area (µm²) | Registers | Setup (ns) | Hold (ns) | Slew / limit (ns) | Cap / limit (fF) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Scheduler | Primary | 33,784.394 | 1,499 | 4.74677 | 0.00654 | 0.12329 / 0.19853 | 24.96649 / 26.70290 |
| Scheduler + cached queues | Primary | 330,823.934 | 25,883 | 4.54084 | −0.00935 | 0.12826 / 0.19853 | 10.73116 / 10.47130 |
| Queue-head reference | Primary | 500,992.912 | 35,253 | 4.41930 | 0.01444 | 0.12826 / 0.19853 | 10.73116 / 10.47130 |
| Scheduler | Small | 15,645.854 | 665 | 4.76492 | 0.00655 | 0.10622 / 0.19853 | 21.28028 / 26.70290 |
| Scheduler + cached queues | Small | 23,866.318 | 1,521 | 4.90311 | −0.00935 | 0.15453 / 0.19853 | 13.49835 / 10.47130 |
| Queue-head reference | Small | 29,876.056 | 2,491 | 4.48937 | 0.01382 | 0.10430 / 0.19853 | 8.93079 / 13.80920 |

| Reference fixture | Profile | Head length and token compare → choice → select/bind | Singleton append/depth → visit update | Debit and refill |
| --- | --- | ---: | ---: | ---: |
| Scheduler | Primary | 6.52982 | 7.24788 | 5.90041 |
| Scheduler + cached queues | Primary | 8.25130 | 7.29382 | 5.90857 |
| Queue-head reference | Primary | 8.18618 | 7.26422 | 6.78076 |
| Scheduler | Small | 6.54797 | 7.30173 | 5.91703 |
| Scheduler + cached queues | Small | 8.45262 | 7.38293 | 6.10872 |
| Queue-head reference | Small | 8.21003 | 7.41324 | 6.78076 |

Focused entries are setup slack in ns. The reference uses Nangate45 typical,
an ideal 10 ns clock with 0.10 ns uncertainty, 0.2/2.0 ns min/max I/O delays,
0.05 ns input transition, and 10 fF output load. Fanout is unconstrained.
The largest mapped data-net fanout is 10 sinks in each fixture.
The cached queue-head reference uses the same profile geometry and selectable
policy with its original wider metadata and registered binding output.

## Commands

```sh
make doctor
make repo-check
python3 tools/check_repository.py
python3 tools/check_light.py
make multi-egress-declarations
make lint
make multi-egress-scheduler-candidate
source .tools/activate.sh
for profile in primary small; do
  python3 dv/designer/multi_egress_scheduler.py --profile "$profile" --jobs 3
  python3 dv/designer/multi_egress_scheduler_sta.py --profile "$profile" --measure-only
done
```

The physical active register is reused on a simultaneous sole-owner retirement
and binding. A previously bound successor becomes active by flipping the
active index. The sampled per-slot clear retires the old owner and the write
captures the new owner. A write takes priority when both target the same slot.

## Open items

- Both composed maps miss data hold by 0.00935 ns on a queue-depth register's
  QN-to-mux feedback loop. The mapped NOR4 output load exceeds its Liberty
  limit by 0.25986 fF in primary and 3.02705 fF in small. The primary reference
  also exceeds its capacitance limit by 0.25986 fF. Composed timing remains open.
- Release timing and reset distribution remain open at the wrapper boundary.
- Independent candidate execution and qualification await the production adapter.
