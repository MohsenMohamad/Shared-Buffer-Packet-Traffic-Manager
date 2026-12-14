# Phase A reproducibility

Frozen base `1280fdd9053042a17be99af4b781fbba963d332a`.
Selection seed `680324539871724905`. Split seed `234573890102654311`.

## Selection

Semantic edits came from the published production contracts and RTL. The
complete population used 18/18/27/35 semantic and 7/7/11/15 mechanical edits
by block, in resource pools, descriptor queues, scheduler, memory and TX order.
The larger module counts occur where modules combine several responsibilities.
The pool wrapper aggregates lane events and grants. The queue wrapper owns
dispatch, addressing and state updates. The scheduler core combines frame
eligibility, drain classification and per-queue and per-port charging.

The mechanical procedure was declared before patch generation. A one-based
line and character column identifies each token. Enumerate executable tokens
after the public port list, excluding comments, declarations, assertion regions,
instrumentation connections, generate guards, loop headers and reset control
negation. The operator pairs are equality complement, comparison inclusivity
change, logical AND/OR swap, logical negation removal, one-bit literal complement,
typed arithmetic sign reversal, and address bit 0-to-1 substitution. Preserve
nonblocking assignment operators and indexed part-select syntax.
`mechanical-inventory.py` implements the eligible inventory on the frozen RTL.
For exact JSON bytes, write its stdout to a file using Python 3 and compare
the digest below.

| Block | Equality | Inclusivity | AND/OR | Negation | Literal | Arithmetic | Address bit | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Resource pools | 2 | 1 | 6 | 0 | 5 | 1 | 0 | 15 |
| Descriptor queues | 4 | 0 | 17 | 4 | 0 | 2 | 0 | 27 |
| Scheduler | 15 | 3 | 47 | 13 | 12 | 6 | 0 | 96 |
| Payload memory and TX | 8 | 4 | 26 | 1 | 4 | 3 | 2 | 48 |

The inventory SHA-256 is
`ba4abf5e48ea3daef99f4e060423f38810aff34e0d268b583be7f7c6eea904ac`.
Enrollment visits module names in ascending SHA-256 of `seed|module`.
In a module, rank candidates by SHA-256 of
`seed|relative-file:line:column:operator:replacement` with UTF-8 encoding.
Visit one candidate per module per round. Accept at most one mechanical edit
per module and line. If an exact or obvious logical duplicate, a patch-apply
failure, a compilation failure, an unsupported construct or a new diagnostic
is found, continue in the seeded order until that block's quota is full.

Four semantic attempts added lint diagnostics. One semantic attempt referenced
a block-local variable out of scope and failed elaboration. One compiled edit
was rejected as a duplicate logical mutation across a connected boundary.
Four mechanical alternates were skipped under the one-per-line rule before
compilation. The rejected-build diagnostics were unused lane bits (one),
expression-width expansion (three), and an out-of-scope identifier (one).
Additional compiled semantic drafts served as quota reserves. Nine included
edits carry a source-level equivalence, reachability, or observability concern.

## Freeze and split

Freeze the full population before assigning either partition. An opaque ID
is `m-` plus an 18-digit BLAKE2s digest (9 bytes) of a UTF-8 basis joined by
`|`: base, relative RTL path, original line, original column, category,
operator, before text, after text. Reject patch and identity collisions.
Group edits at the same source line and related variants across lines by
their decision, incorrect state transition or cross-module handoff. Use the
lexicographically smallest member ID as the group ID.

Within each block put whole groups in the holdout. Among selections of the
required size, minimize the absolute difference between the mechanical
share in that selection and the mechanical share of the block. Order groups
by SHA-256 of `seed|block|group-id`, and resolve ties in favor of inclusion
of the first group at which two assignments differ. The other groups go to
measurement. Compute patch and manifest SHA-256 on the frozen UTF-8 bytes.
The private full-population freeze record has SHA-256
`17da7f8df9bee8630c9e16eaa939d48062c0f43fb5b8bd50105b1d24384898bc`.

## Production compilation

Use the repository's pinned installation and production include directory
`rtl/include/multi_egress`. The production list starts with
`rtl/include/multi_egress/tm_multi_fixed.sv`, followed by sorted
`rtl/multi_egress/*_pkg.sv` files, then sorted remaining
`rtl/multi_egress/*.sv` files. The baseline runs both production tops.
A mutant runs the owning top, `tm_payload_store` for RAM implementations and
`tm_memory_tx_pooled` for the connected controller, pools, queues and scheduler.
Each runs both frontends for all four combinations of `PROFILE=0,1` and
`MEM_RD_LATENCY=1,2`, including configurations where a candidate's generate
branch is inactive. Manifest applicability reflects expected functional scope.

- Verilator 5.054 uses `--lint-only -Wall -Wno-fatal --top-module <top>`,
  the include path, both `-G` overrides and the production file list. Compare
  the diagnostic multiset with the matching baseline after masking coordinates.
- Yosys 0.70+post uses `-Q -T -p` with
  `read_slang --top <top> -Irtl/include/multi_egress -GPROFILE=<p> -GMEM_RD_LATENCY=<l> <files>; hierarchy -check -top <top>`.
  Slang revision `545f88b2ed3a2d20325fbd17413af177a6bca72f`.
- Baseline Verilator emitted eight unused package-parameter warnings for
  the pooled top and ten for the payload store. Slang emitted none.
  Accepted edits introduced no new warnings or elaboration failures.

The study used an allowlisted source projection and aggregate CI metadata.
Production assertion bodies were masked in the review projection and checked
for byte preservation. The pinned doctor gate executed directly in the
projection with health-only inputs. Linked verification material was outside
the projection. Functional execution and effectiveness measurement are pending.
