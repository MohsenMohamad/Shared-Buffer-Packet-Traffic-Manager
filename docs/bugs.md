# RTL defects

## Parked DRR visit moves the cursor twice

In small pure DRR, offer two 192-byte frames to class 0 with quantum 4096,
capacity 192 and refill 1 byte per edge. A 60-byte class-3 dispatch wraps the
cursor back to class 0. At 26 tokens the visit is still parked. The original
cursor advances from 0 to 1 without a pop and binds class 1 first when both
heads become eligible. The class-2 neighbor holds and binds in order 0, 1.

The open bitmap records saved visits. A separate registered current-valid bit
marks whether the cursor names the current visit. Clearing the bit when a
visit parks prevents a later cursor wrap from parking that saved visit again.

Replay with `python3 dv/designer/scheduler_park_witness.py --profile small`
after activating the prepared toolchain. Use `--original` for the before
case. The repaired case holds the cursor through the blocked interval and
binds class 0 before class 1.
