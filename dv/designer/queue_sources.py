"""Production queue source order for designer lint, simulation and mapping."""
INCLUDE = "rtl/include/multi_egress"
PROFILES = {"primary": 0, "small": 1}
RTL = [
    f"{INCLUDE}/tm_multi_fixed.sv",
    "rtl/multi_egress/tm_queue_pkg.sv",
    "rtl/multi_egress/tm_queue_merge.sv",
    "rtl/multi_egress/tm_queue_links.sv",
    "rtl/multi_egress/tm_queue_head_cache.sv",
    "rtl/multi_egress/tm_queues.sv",
]
HEADERS = [f"{INCLUDE}/tm_multi_{name}.svh" for name in ("parameters", "types", "queue_types", "validate")]
LOCKS = ["tools/dependencies.json", "tools/packages.lock.json"]
