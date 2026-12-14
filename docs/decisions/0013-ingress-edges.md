# 0013 Ingress edge choices

**Accepted.** The [ingress contract](../spec/ingress.md) defines the
service, storage and cleanup rules. The traces below describe component
preconditions. Production reachability requires separate evidence.

## A. Capture and service

[Streams and framing](../spec/multi-egress-traffic-manager.md#streams-and-framing)
and IF-02 require registered visibility. Require service of every structurally
eligible old head and ready below two entries on active edges.

| Active edge | Decision and consequence |
| --- | --- |
| Two old beats A,B, drain can pop A, source holds C | Pop A. With guaranteed pop, exchange leaves B,C or ready low leaves B in the FIFO and C held externally. Without a guaranteed pop ready must be low. |
| One old eligible beat A, source offers B after a gap | Consume A and capture B. A discretionary stall would delay service or capture. B first becomes visible next edge. |

Optional full exchange can save one capture edge without requiring a
long pop-to-ready path. Both choices must avoid external combinational
feedthrough and meet the integrated rate.

## B. Space for a header

Apply [DROP eligibility](../spec/multi-egress-traffic-manager.md#admission-and-conservation)
and ADM-06 before testing space for the actual operation. Assume four
completed slots, no local write pop, status space and no drain or cleanup.

| Old head | Effect of always requiring space | Accepted rule |
| --- | --- | --- |
| Legal header lacking a descriptor, with one returned on t | Holding it could turn a rejection into a later grant. | Reject NO_DESCRIPTOR at t and drain. The return cannot rescue it. |
| Fitting header with malformed first keep | Holding it would defer reservation. | Grant and mark abort at t without assembly. |
| Fitting well-framed header | Hold. | Hold without any batch effect. Later ports still compete against the unchanged prefix. |

An accepted old write allows optional staging exchange. Measure the
same-edge classification and service path with the real ready and
allocation paths. Preserve admission latency.

## C. Initial priority and cleanup cadence

Use independent rotating write and cleanup cursors starting at zero.
Preserve each across idle RUN changes and no-grant gaps. Advance past
every grant. Grant one old cleanup context on each active edge with work.

| Trace | Decision and consequence |
| --- | --- |
| First completed heads at 0 and 1 after reset | Grant 0 first. Starting at 1 could reverse publication order. |
| Four simultaneous zero-cell marks in primary at m, priority zero | Serve 0 through 3 at m+1 through m+4. Each must complete on its grant. The earliest possible revisit is m+5, past the common deadline. |
| One zero-cell mark in small at m with no other work | First grant m+1. Completing immediately is legal. Deferring to the next grant is also safe because even with contention it occurs by m+3. |

The [cleanup witnesses](../spec/ingress.md#cleanup-witnesses) distinguish
a guaranteed deadline from a favorable observed schedule. Complete at
last reclaim or first zero-cell grant unless one deferral to the next
grant is safe under every legal continuation. Never defer twice. Keep
the original bounds in both profiles. Measure the independent lookup
and next-head capture path.

## Related obligations

- **Abort/write collision.** [Cell write](../spec/multi-egress-traffic-manager.md#datapath-and-ordered-events)
  and FMT-02 permit a granted old prefix to complete. With one prior
  address and a second granted when a suffix fails, cancellation before
  offer leaves k=1. Commitment appends the second and gives k=2. Both
  advance rotation. Neither permits an orphan allocation or a write of
  offending bytes. A different frame's grant is unaffected.
- **Cleanup before external TLAST.** [Framing](../spec/multi-egress-traffic-manager.md#streams-and-framing)
  and FMT-06 allow a zero-cell abort to complete at m+1 with no further
  input. It must complete by m+4 even if TLAST never arrives. Conversely
  an offending TLAST at m can end drain immediately while cleanup is still
  pending. Block the next header's service until both finish.
- **Admission and publication.** [DROP](0012-drop-only-admission.md) and
  [queue visibility](../spec/multi-egress-interfaces.md#queue-and-binding-records)
  fix decision, final-write and selection edges. Keep the
  [architecture freeze](0010-multi-egress-queue-control.md) open.
