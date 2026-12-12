# Payload memory and TX candidate

| Check | Result |
| --- | --- |
| Doctor, repository, light, ABI layout, repository lint | PASS |
| Independent memory/TX candidate | NOT_RUN, production adapter unbound |
| Small flat designer smoke | PASS, standalone and composed, seeds 17, 31, 53, seed-17 replay and two assertion probes with legal neighbors |
| Small flat service | 811 beats per egress in 811 always-ready edges |
| Small flat R01 setup | +4.721 ns at 10 ns. Includes 8,192 payload bits. |
| Primary SRAM boundary | 524,288 payload bits, one or two assumed cycles. Macro area and internal timing unmeasured. |

## Commands

```sh
make doctor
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
- Remaining designer and R01 results are in the corresponding PR CI jobs.
