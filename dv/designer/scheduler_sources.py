"""Source order for designer scheduler checks and mapping."""
from queue_sources import HEADERS as QUEUE_HEADERS
from queue_sources import INCLUDE, LOCKS, PROFILES
from queue_sources import RTL as QUEUE_RTL

RTL = [
    *QUEUE_RTL,
    *(f"rtl/multi_egress/tm_{name}.sv" for name in (
        "scheduler_pkg", "class_select", "drr_state", "token_bucket", "frame_slots",
        "scheduler_core", "scheduler",
    )),
]
HEADERS = [*QUEUE_HEADERS, f"{INCLUDE}/tm_scheduler_types.svh"]
