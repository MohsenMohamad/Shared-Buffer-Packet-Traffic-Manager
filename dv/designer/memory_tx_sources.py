"""Production memory/TX sources in dependency order."""
from pool_sources import RTL as POOL_RTL
from scheduler_sources import HEADERS as SCHEDULER_HEADERS
from scheduler_sources import INCLUDE, LOCKS, PROFILES
from scheduler_sources import RTL as SCHEDULER_RTL

RTL = [*SCHEDULER_RTL, *POOL_RTL[1:], *(f"rtl/multi_egress/tm_{name}.sv" for name in (
    "memory_tx_pkg", "read_arbiter", "cell_links", "payload_flat", "payload_banked",
    "payload_store", "tx_reader", "tx_slots", "tx_serializer", "tx_returns", "tx_routes",
    "memory_tx", "memory_tx_system", "memory_tx_pooled",
))]
HEADERS = [*SCHEDULER_HEADERS, f"{INCLUDE}/tm_payload_ports.svh", f"{INCLUDE}/tm_payload_types.svh"]
