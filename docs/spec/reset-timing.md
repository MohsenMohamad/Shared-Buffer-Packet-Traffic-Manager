# Reset timing analysis convention

## Production release

The production TM top or an in-tree wrapper owns the active-low raw reset
input and a two-stage release synchronizer on the TM clock. Raw assertion
asynchronously clears both stages and asserts local reset. After raw reset
releases, stage 1 samples one and stage 2 samples stage 1 on each rising
edge. Stage 2 drives local reset release. Hold raw reset across at least
two rising TM edges. Components receive local reset. Their standalone
caller supplies active-low asynchronous assertion held across at least two
rising edges and synchronous release on the component clock.

Raw assertion immediately suppresses packet transfer, disposition valid,
AXI acceptance and response valid, memory commands and prefetch writes.
It invalidates staged work, ownership and outstanding slots. Payload RAM
keeps its contents. A raw reassertion during release or initialization
restarts both stages and cancels pending initialization, RUN and any bus
transaction. The next release follows the same sequence.

| Time | Reset and state | Legal transfer |
| --- | --- | --- |
| Raw assertion, between edges | Both stages and local reset go low. | Transfer and write enables go low. |
| Raw held across two rising edges, then released before E1 | Both stages and local reset stay low until clocked. | Transfers remain suppressed. |
| E1 | Stage 1 goes high after the edge. Stage 2 and local reset stay low. | No transfer. |
| E2 | Stage 2 goes high after the edge. Consumers sampled local reset low. | No transfer on E2. |
| E3 | Consumers first sample local reset high. Initialize free pools and control on this edge with RUN clear. | No packet or payload-memory transfer. |
| E4 | Initialized and idle before the edge. | A completed AXI RUN write may commit. Packet capture remains disabled until the edge after RUN commits. |
| Edge after RUN commits | Initialized and RUN high before the edge. | First eligible packet capture with valid and ready. A RUN commit at E4 permits capture at E5. |

The [payload-memory contract](payload-memory.md#reset-and-restart) defines
old RAM data and the first legal new read. Reset integration owns the
synchronizer RTL, CDC and RDC treatment, pulse-width characterization and
recovery/removal STA at the real consumer endpoints.

## Required separation

Report data setup/max and hold/min, reset recovery/removal and reset fanout as
separate categories. Identify the exact clock/reset launch and capture events,
units, uncertainty, reference library/PVT, drives, loads and min/max IO assumptions.
A successful OpenSTA process or valid report does not establish closure.

Reset is not an ordinary data port for selecting external delay assumptions.
Specify a reset-deassertion envelope from an identified source or a clearly
labeled reference analysis model, independently of the observed pass/fail result.
Asynchronous assertion behavior does not justify excluding deassertion checks.
Do not use a blanket reset false path or increase the minimum delay solely to
remove a recovery/removal violation.

If the source boundary is unknown, retain conditional/unresolved reset closure
and report the required deassertion arrival window and margin. A sensitivity
sweep can explain the requirement; it is not measured evidence that the external
source satisfies it. Keep ordinary data constraints explicit and unchanged in
matched comparisons unless a separately recorded experiment changes them.

## Ownership and historical evidence

[R01](../implementation/tasks/R01-reset-timing.md) owns the common executable
constraint recipe. Allocator and composition studies use it for the real
consumer paths and report all intended path groups.

The original FIFO and allocator studies used their recorded reset IO assumptions
and reported negative removal slack. Preserve those reports/SDCs as historical
measurements. New scenarios receive new source/constraint identities and results;
they do not retroactively turn the original measurements into PASS.

This remains single-corner, ideal-clock, pre-layout analysis. No CTS, routed reset
distribution, physical recovery/removal closure or silicon guarantee is implied.
