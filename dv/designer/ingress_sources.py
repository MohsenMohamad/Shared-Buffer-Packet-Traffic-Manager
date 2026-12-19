"""Production ingress and datapath sources in dependency order."""
from memory_tx_sources import HEADERS as MEMORY_TX_HEADERS
from memory_tx_sources import INCLUDE, LOCKS, PROFILES
from memory_tx_sources import RTL as MEMORY_TX_RTL

RTL = [*MEMORY_TX_RTL, *(f"rtl/multi_egress/tm_{name}.sv" for name in (
    "ingress_admission", "ingress_lane", "ingress", "packet_datapath",
    "packet_datapath_with_store",
))]
HEADERS = [*MEMORY_TX_HEADERS, f"{INCLUDE}/tm_ingress_types.svh"]
WAIVERS = "dv/designer/multi_egress_memory_tx.vlt"
