#!/usr/bin/env python3
"""Map the runtime queue and measure focused paths at the TM04 reference."""
import argparse
import json
import os
from pathlib import Path
import re
import sys
from uuid import uuid4

from queue_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import Case, Run, execute, output, sha
from frontend import read_sources
from queue_control_sta import LIBERTY, mapped_measurements, path_record, timing

REFERENCE = Path("experiments/queue-control")
WRAPPER = "experiments/multi-egress-queues/tm_queue_timing.sv"
TOP = "tm_queue_timing"

GEOMETRY = {
    "primary": dict(egresses=4, descriptors=256, metadata=58, publication=71, head=67, dispatch=13),
    "small": dict(egresses=2, descriptors=8, metadata=45, publication=52, head=49, dispatch=7),
}


def map_design(case, profile):
    path = case.path
    script = (REFERENCE / "mapping.ys.in").read_text()
    fields = {
        "READ": read_sources([*RTL, WRAPPER], TOP, includes=[INCLUDE],
                             params={"PROFILE": PROFILES[profile]}),
        "TOP": TOP, "LIBERTY": LIBERTY, "ABC_CONSTR": REFERENCE / "abc.constr",
        "NETLIST": path / "mapped.v", "JSON": path / "mapped.json", "STATS": path / "stats.json",
    }
    for key, value in fields.items():
        script = script.replace(f"@{key}@", str(value))
    (path / "mapping.ys").write_text(script)
    step = case.execute(["yosys", "-Q", "-T", "-s", path / "mapping.ys"], timeout=1800, stem="mapping")
    if step["result"] != "PASS":
        raise ValueError(step["first_failure"])


def register_outputs(design):
    return {bit: name for name, cell in design["cells"].items() if cell["type"].startswith("DFF")
            for pin in ("Q", "QN") for bit in cell["connections"].get(pin, [])}


def check_queue_layout(design, flops, geometry):
    """Account for every storage bit and every functional wrapper output."""
    egresses = geometry["egresses"]
    descriptors = geometry["descriptors"]
    metadata = geometry["metadata"]
    publication = geometry["publication"]
    queues = 4 * egresses
    desc_width = (descriptors - 1).bit_length()
    depth_width = descriptors.bit_length()
    input_ports = dict(clk=1, rst_n=1, publication=publication, bind_window=egresses,
                       queue_credit_bytes=16 * queues, port_credit_bytes=16 * egresses)
    output_ports = dict(active=queues, depth=queues * depth_width, bound=egresses * publication)
    ports = {name: (row["direction"], len(row["bits"])) for name, row in design["ports"].items()}
    expected = {**{key: ("input", width) for key, width in input_ports.items()},
                **{key: ("output", width) for key, width in output_ports.items()}}
    if ports != expected:
        raise ValueError(f"Mapped queue timing port layout differs: {ports}")

    nets = design["netnames"]
    for name, width in {
        "dut.publication": publication, "dut.published": publication,
        "dut.binding": egresses * publication, "dut.dispatched": egresses * geometry["dispatch"],
        "dut.head": queues * geometry["head"],
    }.items():
        if len(nets[name]["bits"]) != width:
            raise ValueError(f"Mapped queue boundary width differs: {name}")

    def registered_words(pattern, count, width):
        words = [net["bits"] for name, net in nets.items() if re.fullmatch(pattern, name)]
        if len(words) != count or any(len(word) != width for word in words):
            raise ValueError(f"Mapped storage shape differs: {pattern}")
        if any(bit not in flops for word in words for bit in word):
            raise ValueError(f"Mapped storage has unregistered bits: {pattern}")
        registers = {flops[bit] for word in words for bit in word}
        if len(registers) != count * width:
            raise ValueError(f"Mapped storage has merged bits: {pattern}")
        return registers

    descriptor_regs = registered_words(r"dut.head_cache.metadata\[\d+\]", descriptors, metadata)
    cache_regs = registered_words(r"dut.cached", 1, queues * metadata)
    link_regs = registered_words(r"dut.links.g_bank\[\d+\].next_link\[\d+\]",
                                 egresses * descriptors, desc_width)
    state_regs = registered_words(r"dut.queue_state", 1, queues * (1 + 2 * desc_width + depth_width))
    cursor_regs = registered_words(r"g_consumer\[\d+\].cursor", egresses, 2)
    allowed = fixed_lane_bits(geometry)
    binding_bits = design["ports"]["bound"]["bits"]
    functional_bits = [bit for index, bit in enumerate(binding_bits) if ("bound", index) not in allowed]
    if any(bit not in flops for bit in functional_bits):
        raise ValueError("Mapped binding has unregistered functional bits")
    functional = [flops[bit] for bit in functional_bits]
    if len(set(functional)) != len(functional):
        raise ValueError("Mapped binding merged functional fields")
    binding_regs = {flops[bit] for bit in binding_bits if bit in flops}
    groups = (descriptor_regs, cache_regs, link_regs, state_regs, cursor_regs, binding_regs)
    accounted = set().union(*groups)
    if accounted != set(flops.values()) or len(accounted) != sum(map(len, groups)):
        raise ValueError("Mapped queue has missing, overlapping or extra register state")
    return dict(metadata_bits=metadata, descriptor_registers=len(descriptor_regs),
                cache_registers=len(cache_regs), link_registers=len(link_regs),
                queue_registers=len(state_regs), cursor_registers=len(cursor_regs),
                binding_registers=len(binding_regs))


def focus_groups(design, flops, top):

    def bits(pattern):
        found = {bit for name, net in design["netnames"].items()
                 if re.fullmatch(pattern, name) for bit in net["bits"] if isinstance(bit, int)}
        if not found:
            raise ValueError(f"Missing mapped net group: {pattern}")
        return found

    def pins(names):
        if not names:
            raise ValueError("Empty mapped pin group")
        return "[get_pins {" + " ".join(sorted(names)) + "}]"

    def register_pins(group, pin):
        return pins({f"{flops[bit]}/{pin}" for bit in group if bit in flops})

    candidate = top == TOP
    cache = bits(r"dut.cached" if candidate else r"cached\[\d+\]")
    link = bits(r"dut.links.g_bank\[\d+\].next_link\[\d+\]" if candidate else r"next_link\[\d+\]")
    metadata = bits(r"dut.head_cache.metadata\[\d+\]" if candidate else r"metadata\[\d+\]")
    bound = bits(r"bound" if candidate else r"bound_info")
    if candidate:
        # In queue_state_t the active bit precedes the descriptor head.
        state = design["netnames"]["dut.queue_state"]["bits"]
        queues = len(design["ports"]["active"]["bits"])
        desc_bits = len(design["netnames"]["dut.selected_head"]["bits"]) // (queues // 4)
        stride = len(state) // queues
        head = {bit for q in range(queues)
                for bit in state[q * stride + stride - 1 - desc_bits:q * stride + stride - 1]}
    else:
        head = bits(r"head")

    def path(start, end):
        return f"-from {register_pins(start, 'CK')} -to {register_pins(end, 'D')}"

    groups = {
        "SUCCESSOR": path(link, head),
        "REFILL": path(link, cache),
        "ADDRESS_REFILL": path(head, cache),
        "METADATA": path(metadata, cache),
        "DISPATCH": path(cache, bound),
    }
    if candidate:
        groups["RESET_WRITE"] = f"-rise_from [get_ports rst_n] -to {register_pins(link | metadata, 'D')}"
    return groups


def fixed_lane_bits(geometry):
    """Port coordinates are fixed by the physical lane of each binding."""
    lanes = geometry["egresses"]
    egress_bits = (lanes - 1).bit_length()
    qid_base = geometry["metadata"] + (geometry["descriptors"] - 1).bit_length()
    width = geometry["publication"]
    return {("bound", lane * width + qid_base + 2 + bit): str((lane >> bit) & 1)
            for lane in range(lanes) for bit in range(egress_bits)}


def measure(case, path, top, geometry=None):
    design = json.loads((path / "mapped.json").read_text())["modules"][top]
    flops = register_outputs(design)
    layout = check_queue_layout(design, flops, geometry) if geometry else None
    groups = focus_groups(design, flops, top)
    focus = []
    for name, selection in groups.items():
        for delay in ("max", "min"):
            token = f"TM_{name}_{delay}"
            focus.extend([
                f"puts {token}_BEGIN",
                f"report_checks {selection} -path_delay {delay} -group_path_count 1 "
                "-sort_by_slack -digits 5 -fields {slew capacitance fanout} -format full_clock_expanded",
                f"puts {token}_END",
            ])
    reference = (REFERENCE / "timing.tcl").read_text()
    script = case.path / "focus.tcl"
    script.write_text(reference.replace("puts TM_STA_DONE", "\n".join(focus) + "\nputs TM_STA_DONE"))
    env = dict(os.environ, TM_LIBERTY=str(LIBERTY), TM_NETLIST=str(path / "mapped.v"),
               TM_TOP=top, TM_SDC=str(REFERENCE / "reference.sdc"))
    case.data["analysis_env"] = {key: env[key] for key in ("TM_LIBERTY", "TM_NETLIST", "TM_TOP", "TM_SDC")}
    step = execute(["sta", "-no_init", "-exit", script], case.path, "sta", 900, env=env)
    case.data["steps"].append(step)
    if step["result"] != "PASS":
        raise ValueError(step["first_failure"])
    log = output(step)
    data = timing(log)
    for group in groups:
        for delay in ("max", "min"):
            token = f"TM_{group}_{delay}"
            section = log.split(token + "_BEGIN", 1)[1].split(token + "_END", 1)[0]
            path_data = path_record(section)
            arcs = re.findall(r"(?m)^\s*[\d. -]+[v^]\s+\S+\s+\(([A-Z][A-Z0-9]+_X\d+)\)", section)
            path_data["logic_levels"] = sum(not cell.startswith("DFF") for cell in arcs)
            data[f"{group.lower()}_{delay}"] = path_data
    mapped = mapped_measurements(path, top, constant_outputs=fixed_lane_bits(geometry) if geometry else None)
    if data["registers"] != mapped["flops"] or data["outputs"] != sum(mapped["outputs"].values()):
        raise ValueError("OpenSTA and mapping endpoint counts differ")
    return {"timing": data, "mapping": mapped, "queue_layout": layout,
            "netlist_sha256": sha(path / "mapped.v")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--reference", type=Path, help="Directory holding the matching TM04 map")
    parser.add_argument("--reuse-map", type=Path, help="Previously mapped candidate with identical RTL")
    parser.add_argument("--measure-only", action="store_true",
                        help="Require complete measurements and report timing violations separately")
    args = parser.parse_args()
    if sha(LIBERTY) != json.loads(Path(LOCKS[0]).read_text())["liberty"]["sha256"]:
        parser.error("Liberty checksum differs from the tool lock")
    path = ROOT / ".build/runs" / f"queues-sta-{args.profile}-{uuid4().hex[:8]}"
    sources = [*RTL, *HEADERS, *LOCKS, WRAPPER, "dv/designer/multi_egress_queues_sta.py",
               "dv/designer/queue_sources.py", "tools/frontend.py", "tools/queue_control_sta.py",
               *(str(REFERENCE / name) for name in ("queue_head.sv", "reference.sdc",
                                                     "abc.constr", "mapping.ys.in", "timing.tcl"))]
    run = Run(path, args.profile, sources)
    run.provenance["liberty_sha256"] = sha(LIBERTY)
    case = Case(run, "mapped")
    try:
        if args.reuse_map is None:
            map_design(case, args.profile)
        report = measure(case, args.reuse_map or case.path, TOP, GEOMETRY[args.profile])
        measured = report["timing"]
        data_pass = all(measured[k]["slack_ns"] >= 0 for k in ("data_max", "data_min"))
        electrical = all(measured["electrical"][k]["met"] for k in ("max slew", "max capacitance"))
        case.finish("PASS" if data_pass and electrical else "FAIL",
                    None if data_pass and electrical else "R01 data timing or electrical miss",
                    measurement="PASS",
                    **report)
    except (IndexError, KeyError, OSError, ValueError) as error:
        case.finish("TOOL_ERROR", str(error))
    if args.reference:
        reference = Case(run, "tm04-reference")
        try:
            report = measure(reference, args.reference, "queue_head")
            reference.finish("PASS", None, **report)
        except (IndexError, KeyError, OSError, ValueError) as error:
            reference.finish("TOOL_ERROR", str(error))
    result = run.finish()
    if args.measure_only and case.data.get("measurement") == "PASS" and (
        not args.reference or reference.data["result"] == "PASS"
    ):
        return 0
    return result


if __name__ == "__main__":
    sys.exit(main())
