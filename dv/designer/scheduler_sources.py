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

ORIGINAL_RTL = "e5cddea1fba246858b8a68bd9cf343142ef4126d"


def stage_original_rtl(case):
    """Read the exact original HDL without importing another owner's sources."""
    import hashlib
    import subprocess

    root = case.path / "original"
    digests = {}
    for name in (*RTL, *HEADERS):
        data = subprocess.check_output(["git", "show", f"{ORIGINAL_RTL}:{name}"])
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        digests[name] = hashlib.sha256(data).hexdigest()
    case.data.update(original_rtl=ORIGINAL_RTL, original_rtl_digests=digests)
    return [str(root / name) for name in RTL], str(root / INCLUDE)
