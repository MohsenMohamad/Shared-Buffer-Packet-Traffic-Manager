#!/usr/bin/env python3
"""Map the production datapath and measure actual ingress paths with R01."""
import argparse
import json
import os
from pathlib import Path
import re
import sys
from uuid import uuid4

from ingress_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import Case, Run, execute, output, sha
from frontend import read_sources
from queue_control_sta import LIBERTY, path_record

REFERENCE = Path("experiments/queue-control")


def map_design(case, top, profile, latency):
    recipe = (REFERENCE / "mapping.ys.in").read_text().replace(
        "abc -liberty", f"abc -script {REFERENCE / 'abc-short.script'} -liberty")
    replacements = {
        "READ": read_sources(RTL, top, [INCLUDE], params={
            "PROFILE": profile, "MEM_RD_LATENCY": latency,
        }),
        "TOP": top, "LIBERTY": LIBERTY, "ABC_CONSTR": REFERENCE / "abc.constr",
        "NETLIST": case.path / "mapped.v", "JSON": case.path / "mapped.json",
        "STATS": case.path / "stats.json",
    }
    for name, value in replacements.items():
        recipe = recipe.replace(f"@{name}@", str(value))
    script = case.path / "mapping.ys"
    script.write_text(recipe)
    step = case.execute(["yosys", "-Q", "-T", "-s", script], timeout=1800, stem="mapping")
    if step["result"] != "PASS":
        raise ValueError(step["first_failure"])
    stats = json.loads((case.path / "stats.json").read_text())["modules"]["\\" + top]
    if stats["area"] <= 0:
        raise ValueError("Missing mapped area")
    return stats["area"]


def endpoints(design, mapped_store, latency):
    nets, cells = design["netnames"], design["cells"]
    flop_drivers = {
        bit: name for name, cell in cells.items() if cell["type"].startswith("DFF")
        for port in ("Q", "QN") for bit in cell["connections"].get(port, [])
    }
    drivers = {
        bit: f"{name}/{port}" for name, cell in cells.items()
        for port, bits in cell["connections"].items()
        if cell["port_directions"][port] == "output" for bit in bits
    }
    counts = {}
    missing = {}

    def pins(label, pattern, kind=None, selection=slice(None)):
        bits = {bit for name, net in nets.items() if re.fullmatch(pattern, name)
                for bit in net["bits"][selection] if isinstance(bit, int)}
        if kind:
            result = {f"{flop_drivers[bit]}/{kind}" for bit in bits if bit in flop_drivers}
        else:
            result = {drivers[bit] for bit in bits if bit in drivers}
        counts[label] = len(result)
        if not result:
            missing[label] = f"Missing endpoint set ({pattern}, {kind})"
            return f"MISSING_{label}"
        return "[get_pins {" + " ".join(sorted(result)) + "}]"

    prefix = r"datapath\." if mapped_store else ""
    rx = prefix + r"rx\."
    lane = rx + r"g_ingress\[\d+\]\.lane\."
    capture = pins("capture", lane + r"capture_mem\[\d+\]", "CK")
    receive = pins("receive", lane + r"(receiving_slot_q|bytes_left_q|owner\[\d+\])", "D")
    stage = pins("stage", lane + r"(stage_data\[\d+\]|closed_q)", "D")
    stage_launch = pins("stage_launch", lane + r"(stage_data\[\d+\]|closed_q|stage_head_q)", "CK")
    cleanup_start = pins("cleanup_start", lane + "cleanup_q", "CK")
    count_width = len(design["ports"]["free_cells"]["bits"])
    head_bits = slice(count_width, 2*count_width-1)
    cleanup_address = pins("cleanup_address", lane + "cleanup_q", "CK", head_bits)
    cleanup_head = pins("cleanup_next_head", lane + "cleanup_q", "D", head_bits)
    rank = pins("reserve_commit", prefix + "reserve_commit")
    pools = prefix + r"pooled\.pools\."
    held = pins("credit_launch", pools + r"accounting\.unreserved|" + prefix + r"pool_held", "CK")
    returns = pins("credit_return", pools + r"accounting\.unreserved|" + prefix + r"pool_held", "D")
    free_cells = pins("old_free_cells", pools + r"cells\.free_bits", "CK")
    publication = pins("publication", rx + "publication_q", "CK")
    pub_dest = pins("publication_destination", rx + "publication_q", "D")
    links = prefix + r"pooled\.system\.links\.successors\[\d+\]"
    link_store = pins("link_store", links, "D")
    link_launch = pins("link_launch", links, "CK")

    if mapped_store:
        store = r"store\.g_(flat|banked)\.store\."
        ram_dest = pins("ram_write", store + r".*(storage|memory|cells).*", "D")
        ram_read = pins("ram_read", store + (r"read_data" if latency == 1 else r"bank_data\[\d+\]"), "D")
        ram_address = ram_dest
        ram_data = ram_dest
    else:
        ram_dest = "[get_ports {ram_write*}]"
        ram_read = "[get_ports {ram_read*}]"
        counts["ram_write"] = len(design["ports"]["ram_write"]["bits"])
        counts["ram_read"] = len(design["ports"]["ram_read"]["bits"])
        address_ports = " ".join(f"ram_write[{bit}]" for bit in range(512, counts["ram_write"]))
        data_ports = " ".join(f"ram_write[{bit}]" for bit in range(512))
        ram_address = "[get_ports {" + address_ports + "}]"
        ram_data = "[get_ports {" + data_ports + "}]"
    groups = {
        "admission_dynamic": f"-from [concat [get_ports {{policy* dynamic_policy}}] {held}] -through {rank} -to {receive}",
        "prefix_accounting": f"-from {capture} -to {returns}",
        "descriptor_projection": f"-from {capture} -through {rank} -to {receive}",
        "capture_eligibility": f"-from {capture} -to {stage}",
        "write_arbitration_ram": f"-from {stage_launch} -to {ram_dest}",
        "ram_address": f"-from {free_cells} -to {ram_address}",
        "ram_payload_data": f"-from {stage_launch} -to {ram_data}",
        "write_append": f"-from {stage_launch} -to {link_store}",
        "final_write_publication": f"-from {stage_launch} -to {pub_dest}",
        "publication_ecn": f"-from [concat {held} {publication}] -to [get_ports {{publication*}}]",
        "cleanup_link_traversal": f"-from {cleanup_address} -to {cleanup_head}",
        "cleanup_link_data": f"-from {link_launch} -to {cleanup_head}",
        "cleanup_credit_return": f"-from {cleanup_start} -to {returns}",
        "tx_feedback_credit": f"-from [get_ports {{egress_ready*}}] -to {returns}",
        "ram_read": f"-to {ram_read}",
    }
    return {label: command for label, command in groups.items() if "MISSING_" not in command}, counts, missing


def measure(case, top, mapped_store, latency):
    design = json.loads((case.path / "mapped.json").read_text())["modules"][top]
    deck = (REFERENCE / "timing.tcl").read_text().split("puts TM_STA_DONE", 1)[0]
    scopes, counts, missing = endpoints(design, mapped_store, latency)
    for name, points in scopes.items():
        deck += (f"puts {name}_BEGIN\nreport_checks {points} -path_delay max "
                 "-group_path_count 1 -sort_by_slack -digits 5 -format full_clock_expanded\n"
                 f"puts {name}_END\n")
    for check in ("capacitance", "slew", "fanout"):
        deck += (f"puts {check}_BEGIN\nreport_check_types -max_{check} "
                 f"-violators -max_count 1000000 -digits 5\nputs {check}_END\n")
    script = case.path / "timing.tcl"
    script.write_text(deck + "puts TM_STA_DONE\nexit\n")
    env = dict(os.environ, TM_LIBERTY=str(LIBERTY), TM_NETLIST=str(case.path / "mapped.v"),
               TM_TOP=top, TM_SDC=str(REFERENCE / "reference.sdc"))
    step = execute(["sta", "-no_init", "-exit", script], case.path, "sta", 900, env=env)
    case.data["steps"].append(step)
    log = output(step)
    if step["result"] != "PASS" or "TM_STA_DONE" not in log or re.search(r"(?im)^\s*(error|warning):", log):
        raise ValueError("OpenSTA failed or emitted diagnostics")

    def section(name):
        return log.split(name + "_BEGIN", 1)[1].split(name + "_END", 1)[0]

    paths = {name: path_record(section(name)) for name in ("TM_DATA_max", "TM_DATA_min",
             "TM_RESET_max", "TM_RESET_min", "TM_RESET_CONTROL_max", "TM_RESET_CONTROL_min")}
    for name in scopes:
        try:
            paths[name] = path_record(section(name))
        except ValueError as error:
            missing[name] = str(error)
    electrical = {}
    for check in ("capacitance", "slew", "fanout"):
        lines = [line.strip() for line in section(check).splitlines() if "(VIOLATED)" in line]
        electrical[check] = {"violations": len(lines), "worst": lines[0] if lines else None}
    names = {}
    for name, net in design["netnames"].items():
        for index, bit in enumerate(net["bits"]):
            if isinstance(bit, int) and (bit not in names or names[bit].startswith("_")):
                names[bit] = name if len(net["bits"]) == 1 else f"{name}[{index}]"
    for rule in electrical.values():
        if rule["worst"]:
            pin = rule["worst"].split()[0]
            cell, _, terminal = pin.partition("/")
            connection = design["cells"].get(cell, {}).get("connections", {}).get(terminal, ())
            if connection:
                rule["net"] = names.get(connection[0])

    fanout = {}
    for cell in design["cells"].values():
        for port, bits in cell["connections"].items():
            if cell["port_directions"][port] == "input":
                for bit in bits:
                    if isinstance(bit, int):
                        fanout[bit] = fanout.get(bit, 0) + 1
    clock = design["ports"]["clk"]["bits"][0]
    reset = design["ports"]["rst_n"]["bits"][0]
    largest_data_bit = max((bit for bit in fanout if bit not in (clock, reset)), key=fanout.get)
    electrical["fanout"]["largest_sink_count"] = max(fanout.values())
    electrical["fanout"]["largest_data_sink_count"] = fanout[largest_data_bit]
    electrical["fanout"]["largest_data_net"] = names.get(largest_data_bit)
    electrical["fanout"]["clock_sink_count"] = fanout[design["ports"]["clk"]["bits"][0]]
    electrical["fanout"]["reset_sink_count"] = fanout[design["ports"]["rst_n"]["bits"][0]]
    library = LIBERTY.read_text()
    electrical["fanout"]["liberty_limit_defined"] = bool(
        re.search(r"(?m)^\s*(?:default_)?max_fanout\s*:", library))
    return paths, counts, missing, electrical


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--latency", type=int, choices=(1, 2), required=True)
    parser.add_argument("--baseline-only", action="store_true",
                        help="Map the existing pooled datapath and identical standalone store")
    args = parser.parse_args()
    profile = PROFILES[args.profile]
    mapped_store = args.profile == "small"
    top = "tm_packet_datapath_with_store" if mapped_store else "tm_packet_datapath"
    lock = json.loads(Path(LOCKS[0]).read_text())["liberty"]
    if sha(LIBERTY) != lock["sha256"]:
        parser.error("Prepared Liberty differs from the lock")
    run = Run(ROOT / ".build/runs" / f"ingress-sta-{args.profile}-{args.latency}-{uuid4().hex[:8]}",
              args.profile, [*RTL, *HEADERS, *LOCKS, __file__, str(REFERENCE)])
    run.scope = "Real packet datapath and R01 timing, ideal clock and pre-layout"
    run.provenance["liberty"] = lock
    if args.baseline_only:
        for baseline in ("tm_memory_tx_pooled", "tm_payload_store") if mapped_store else (
                "tm_memory_tx_pooled",):
            case = Case(run, baseline)
            try:
                area = map_design(case, baseline, profile, args.latency)
                case.finish("PASS", area_um2=area)
            except (OSError, ValueError, KeyError) as error:
                case.finish("TOOL_ERROR", str(error))
        return run.finish()

    case = Case(run, "composed")
    try:
        area = map_design(case, top, profile, args.latency)
        paths, counts, missing, electrical = measure(case, top, mapped_store, args.latency)
        ok = not missing and paths["TM_DATA_max"]["slack_ns"] >= 0 and all(
            path["slack_ns"] >= 0 for name, path in paths.items() if not name.startswith("TM_"))
        case.finish("PASS" if ok else "FAIL",
                    None if ok else "R01 setup or path endpoint coverage",
                    area_um2=area, paths=paths, endpoints=counts, missing_paths=missing,
                    electrical=electrical, latency=args.latency, mapped_payload=mapped_store,
                    payload_bits=8192 if mapped_store else 524288)
    except (OSError, ValueError, KeyError) as error:
        case.finish("TOOL_ERROR", str(error))
    return run.finish()


if __name__ == "__main__":
    sys.exit(main())
