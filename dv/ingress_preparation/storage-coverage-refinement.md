# Length sweep and storage fixture coverage

This checkpoint extends the [component refinement](coverage-refinement.md).
Its checks run before publication statistics are reported. Positive bins
come from sampled, accepted checker observations. A fault never closes a
positive bin.

| Configuration | Mandatory directed bins for this fixture campaign |
| --- | --- |
| Primary ingress component | One checked publication for each of 1,477 lengths from 60 to 1,536, and one disposition per captured frame after drain |
| Small ingress component | One checked publication for each of 133 lengths from 60 to 192, and one disposition per captured frame after drain |
| Each ingress component | At least one old prefix write canceled on its own abort edge, and its committed neighbor on a separate controlled run |
| Primary ingress component | Zero-cell isolated defer and immediate neighbor, new mark after one capture edge, new mark before the next grant with a nonzero scan cursor, and four pending aborts requiring immediate completion |
| Primary × L=1 and L=2 | Two bindings and nonfinal lookups, two live due captures, held output, two accepted returns, and two reset events including dirty restart |
| Small × L=1 and L=2 | Same storage bins on its last egress and within its own physical cell address space |

The sweep sends each legal length over actual ingress signals and indexes the
bin from checked publication metadata. The existing oracle checks each
service, keep, assembled cell word, physical allocation, final write, and
disposition. The positive scope is the ingress component.

The storage fixture uses one egress with two consecutive issues, distinct
prefetch slots, two packet cells, held first and final beats, and an
asynchronous restart while the first old read is pending. Data is checked
from captured input. It runs at both fixed latencies and keeps ghost RAM
responses visible across reset without a live reservation. Separate SV
fault pairs target wrong destination slot, omitted eligible final offer,
and stale capture. A fault must match its expected first detector and edge.

TM20 qualifies simultaneous egress arbitration, six occupied prefetch
slots, related issue and retirement credit transitions, successor binding
and promotion, concurrent independent lookups, and the composed workload
and hazard crosses. The approved scope retains the directed storage
fixtures above in TM18. [Approved scope revision](scope-revision.md) · [TM20 plan](qualification-plan.md) · [Final execution record](execution.md)
