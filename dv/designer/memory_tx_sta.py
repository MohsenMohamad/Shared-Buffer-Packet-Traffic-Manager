#!/usr/bin/env python3
"""Measure composed memory/TX at the locked R01 reference."""
import argparse
import json
import math
import os
from pathlib import Path
import re
import sys
from uuid import uuid4

from memory_tx_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import Case, Run, execute, output, sha
from frontend import read_sources
from queue_control_sta import LIBERTY, path_record

REFERENCE = Path("experiments/queue-control")
FIXTURE = "experiments/multi-egress-memory-tx/tm_memory_tx_timing.sv"
TOP = Path(FIXTURE).stem


def map_design(case, profile, latency, baseline, map_payload):
    path = case.path
    read = read_sources([*RTL, FIXTURE], TOP, [INCLUDE], params={
        "PROFILE": profile, "MEM_RD_LATENCY": latency, "BASELINE": int(baseline),
        "MAP_PAYLOAD": int(map_payload),
    })
    recipe = (REFERENCE / "mapping.ys.in").read_text().replace(
        "abc -liberty", f"abc -script {REFERENCE / 'abc-short.script'} -liberty")
    for name, value in dict(READ=read, TOP=TOP, LIBERTY=LIBERTY,
                            ABC_CONSTR=REFERENCE / "abc.constr", NETLIST=path / "mapped.v",
                            JSON=path / "mapped.json", STATS=path / "stats.json").items():
        recipe = recipe.replace(f"@{name}@", str(value))
    script = path / "mapping.ys"
    script.write_text(recipe)
    step = case.execute(["yosys", "-Q", "-T", "-s", script], timeout=1800, stem="mapping")
    if step["result"] != "PASS":
        raise ValueError(step["first_failure"])
    stats = json.loads((path / "stats.json").read_text())["modules"]["\\" + TOP]
    area = stats["area"]
    if not math.isfinite(area) or area <= 0:
        raise ValueError("Invalid mapped standard-cell area")
    return area


def endpoint_groups(design, map_payload, latency):
    nets, cells = design["netnames"], design["cells"]
    drivers = {bit: (name, pin) for name, cell in cells.items()
               for pin, bits in cell["connections"].items()
               if cell["port_directions"][pin] == "output" for bit in bits if isinstance(bit, int)}

    def connected_pins(bits, flop_pin, label):
        found = set()
        for bit in bits & drivers.keys():
            name, pin = drivers[bit]
            if flop_pin is None:
                found.add(f"{name}/{pin}")
            elif cells[name]["type"].startswith("DFF"):
                found.add(f"{name}/{flop_pin}")
        if not found:
            raise ValueError(f"Missing endpoint set {label} {flop_pin}")
        return "[get_pins {" + " ".join(sorted(found)) + "}]"

    def pins(pattern, flop_pin=None, selection=slice(None)):
        bits = {bit for name, net in nets.items() if re.fullmatch(pattern, name)
                for bit in net["bits"][selection] if isinstance(bit, int)}
        return connected_pins(bits, flop_pin, pattern)

    def ports(names):
        return "[get_ports {" + names + "}]"

    ctrl = r"g_tx\.system\.controller\."
    lane = ctrl + r"g_tx\[\d+\]\."
    reader = lane + r"reader\."
    traversal = reader + "traversal"
    states = lane + r"slots\.state"
    buffered = lane + r"slots\.payload"
    address_width = len(design["ports"]["ram_read"]["bits"]) - 1
    address_bits = slice(0, address_width)
    select = pins(r"g_tx\.system\.ram_read", selection=address_bits)
    next_link = pins(r"g_tx\.system\.tx_next")
    # The low bits of a traversal record hold its current address.
    next_addresses = {bit for name, net in nets.items() if re.fullmatch(traversal, name)
                      for start in (0, len(net["bits"])//2)
                      for bit in net["bits"][start:start+address_width]}
    feedback = connected_pins(next_addresses, "D", "traversal address")
    owners = pins(r"g_tx\.system\.scheduler\.scheduler\.slots", "CK")
    lanes = len(design["ports"]["tx_final"]["bits"])
    lane_bits = len(design["ports"]["egress"]["bits"]) // lanes
    data_start = lane_bits - 65

    def packet_ports(indices):
        return ports(" ".join(f"egress[{lane*lane_bits+bit}]" for lane in range(lanes) for bit in indices))

    tx_data = packet_ports(range(data_start, lane_bits-1))
    tx_valid = packet_ports([lane_bits-1])
    tx_metadata = packet_ports(range(data_start-9))
    read_start = f"[concat {pins(traversal, 'CK')} {owners} {pins(states, 'CK')}]"
    launch_payload = pins(buffered, "CK")
    payload_paths = {}
    if map_payload:
        store = r"g_tx\.g_payload\.payload\.g_(flat|banked)\.store\."
        first_stage = pins(store + ("read_data" if latency == 1 else r"bank_data\[\d+\]"), "D")
        ram_read = f"-from {read_start} -through {select} -to {first_stage}"
        ram_launch = pins(r"g_tx\.system\.ram_data", "CK")
        if latency == 2:
            bank_launch = pins(store + r"bank_data\[\d+\]", "CK")
            bank_stage = pins(r"g_tx\.system\.ram_data", "D")
            payload_paths["bank_selection"] = f"-from {bank_launch} -to {bank_stage}"
    else:
        ram_read = f"-from {read_start} -to {ports('ram_read*')}"
        ram_launch = ports("external_ram_data*")
    return {
        "issue_link": f"-from {read_start} -through {select} -through {next_link} -to {feedback}",
        "buffered_data_offer": f"-from {launch_payload} -to {tx_data}",
        "buffered_valid_offer": f"-from {pins(states, 'CK')} -to {tx_valid}",
        "active_metadata_offer": f"-from {owners} -to {tx_metadata}",
        "address_ram": ram_read,
        "ram_slot_write": f"-from {ram_launch} -to {pins(buffered, 'D')}",
        "credit_grant": f"-from {pins(states, 'CK')} -to {ports(f'ram_read[{address_width}]')}",
        "accept_promotion": f"-from {ports('egress_ready*')} -to {pins(r'g_tx\.system\.active_index', 'D')}",
        "accept_returns": f"-from {ports('egress_ready*')} -to {ports('tx_present* tx_final*')}",
        **payload_paths,
    }


def measure(case, map_payload, latency):
    path = case.path
    design = json.loads((path / "mapped.json").read_text())["modules"][TOP]
    scopes = {"setup": "-from $data_start -to $data_end", **endpoint_groups(design, map_payload, latency)}
    deck = (REFERENCE / "timing.tcl").read_text().split("foreach delay", 1)[0]
    for name, endpoints in scopes.items():
        deck += (f"puts {name}_BEGIN\nreport_checks {endpoints} -path_delay max "
                 "-group_path_count 1 -sort_by_slack -digits 5 -format full_clock_expanded\n"
                 f"puts {name}_END\n")
    script = path / "timing.tcl"
    script.write_text(deck + "puts TM_STA_DONE\nexit\n")
    env = dict(os.environ, TM_LIBERTY=str(LIBERTY), TM_NETLIST=str(path / "mapped.v"),
               TM_TOP=TOP, TM_SDC=str(REFERENCE / "reference.sdc"))
    step = execute(["sta", "-no_init", "-exit", script], path, "sta", 900, env=env)
    case.data["steps"].append(step)
    log = output(step)
    if step["result"] != "PASS" or "TM_STA_DONE" not in log or re.search(r"(?im)^\s*(error|warning):", log):
        raise ValueError("OpenSTA failed or reported diagnostics")
    return {name: path_record(log.split(name + "_BEGIN", 1)[1].split(name + "_END", 1)[0])
            for name in scopes}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--latency", type=int, choices=(1, 2), required=True)
    args = parser.parse_args()
    lock = json.loads(Path(LOCKS[0]).read_text())["liberty"]
    if sha(LIBERTY) != lock["sha256"]:
        parser.error("Prepared Liberty differs from the lock")
    run = Run(ROOT / ".build/runs" / f"memory-tx-sta-{args.profile}-{args.latency}-{uuid4().hex[:8]}",
              args.profile, [*RTL, *HEADERS, *LOCKS, FIXTURE, __file__, str(REFERENCE)])
    run.scope = "R01 scheduler, queues, link store and TX reference measurement"
    run.provenance["liberty"] = lock
    try:
        baseline = Case(run, "scheduler-queues")
        base_area = map_design(baseline, PROFILES[args.profile], args.latency, True, False)
        baseline.finish("PASS", area_um2=base_area)
        integrated = Case(run, "scheduler-queues-memory-tx")
        has_storage = args.profile == "small"
        area = map_design(integrated, PROFILES[args.profile], args.latency, False, has_storage)
        control_area = area
        if has_storage:
            boundary = Case(run, "external-payload-comparison")
            control_area = map_design(boundary, PROFILES[args.profile], args.latency, False, False)
            boundary.finish("PASS", area_um2=control_area)
        paths = measure(integrated, has_storage, args.latency)
        passes = all(path["slack_ns"] >= 0 for path in paths.values())
        integrated.finish("PASS" if passes else "FAIL", None if passes else "R01 setup violation",
                          area_um2=area, incremental_tx_um2=control_area - base_area,
                          payload_storage_increment_um2=area - control_area if has_storage else None,
                          payload_bits=8192 if has_storage else 524288, latency=args.latency,
                          payload_boundary="mapped" if has_storage else "explicit unmeasured SRAM",
                          timing=paths, electrical="not repaired at trial-map stage",
                          hold="pre-CTS, not evaluated")
    except (OSError, ValueError, KeyError) as error:
        [case for case in run.cases if "result" not in case.data][-1].finish("TOOL_ERROR", str(error))
    return run.finish()


if __name__ == "__main__":
    sys.exit(main())
