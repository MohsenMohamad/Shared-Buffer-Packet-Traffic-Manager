#!/usr/bin/env python3
"""Map the scheduler boundaries and the queue-control reference."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from uuid import uuid4

from scheduler_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL, stage_original_rtl

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import Case, Run, execute, output, sha
from frontend import read_sources
from queue_control_geometry import PROFILES as GEOMETRY
from queue_control_sta import LIBERTY, mapped_measurements, path_record, timing

REFERENCE = Path("experiments/queue-control")
FIXTURES = {
    "scheduler": "experiments/multi-egress-scheduler/tm_scheduler_only_timing.sv",
    "scheduler-queue": "experiments/multi-egress-scheduler/tm_scheduler_queue_timing.sv",
    "queue-head": str(REFERENCE / "queue_head.sv"),
}


def map_design(case, profile, fixture, original):
    source = FIXTURES[fixture]
    top = Path(source).stem
    if fixture == "queue-head":
        g = GEOMETRY[profile]
        read = read_sources([source], top, defines=["QUEUE_CONTROL_CONNECTED"],
                            params=dict(P=g.ports, N_CELL=g.cells, N_DESC=g.descriptors,
                                        CACHED=1, TOKEN_FEEDBACK=1))
    else:
        rtl, include = stage_original_rtl(case) if original else (RTL, INCLUDE)
        read = read_sources([*rtl, source], top, includes=[include],
                            params={"PROFILE": PROFILES[profile]})
    path = case.path
    template = (REFERENCE / "mapping.ys.in").read_text()
    template = template.replace("abc -liberty", f"abc -script {REFERENCE / 'abc-short.script'} -liberty")
    for key, value in dict(READ=read, TOP=top, LIBERTY=LIBERTY,
                           ABC_CONSTR=REFERENCE / "abc.constr", NETLIST=path / "mapped.v",
                           JSON=path / "mapped.json", STATS=path / "stats.json").items():
        template = template.replace(f"@{key}@", str(value))
    script = path / "mapping.ys"
    script.write_text(template)
    step = case.execute(["yosys", "-Q", "-T", "-s", script], timeout=1800, stem="mapping")
    if step["result"] != "PASS":
        raise ValueError(step["first_failure"])
    return top


def focus_paths(design, fixture):
    nets = design["netnames"]
    cells = design["cells"]
    flops = {bit: name for name, cell in cells.items() if cell["type"].startswith("DFF")
             for pin in ("Q", "QN") for bit in cell["connections"].get(pin, [])}

    def bits(pattern):
        found = {bit for name, value in nets.items() if re.fullmatch(pattern, name)
                 for bit in value["bits"] if isinstance(bit, int)}
        if not found:
            raise ValueError(f"Missing mapped signal {pattern}")
        return found

    def cell_pins(signal, pin):
        names = {f"{flops[bit]}/{pin}" for bit in bits(signal) if bit in flops}
        if not names:
            raise ValueError(f"No {pin} pins for {signal}")
        return "[get_pins {" + " ".join(sorted(names)) + "}]"

    def through(signal):
        selected = bits(signal)
        pins = []
        for name, cell in cells.items():
            for pin, port_bits in cell["connections"].items():
                if cell["port_directions"][pin] == "output" and selected.intersection(port_bits):
                    pins.append(f"{name}/{pin}")
        if not pins:
            raise ValueError(f"No driver pins for {signal}")
        return "[get_pins {" + " ".join(sorted(pins)) + "}]"

    if fixture == "queue-head":
        choice = through(r"pop")
        bound = cell_pins(r"bound", "D")
        tokens = cell_pins(r"registered_tokens\..*\.balance", "D")
        visit = cell_pins(r"(deficit|open_visit|cursor)", "D")
        cached = cell_pins(r"cached\[\d+\]", "CK")
        balances = cell_pins(r"registered_tokens\..*\.balance", "CK")
        refill = "[get_ports {queue_rate* port_rate*}]"
        return {
            "head_choice_bind": f"-from [concat {cached} {balances}] -through {choice} -to {bound}",
            "append_visit": f"-from [get_ports {{publish publish_q*}}] -to {visit}",
            "debit_refill": f"-from [concat {cached} {balances} {refill}] -to {tokens}",
        }

    core = r"(dut\.)?scheduler"
    choice = through(core + r"\.select_head")
    bound = cell_pins(core + r"\.slots", "D")
    visit = cell_pins(core + r"\.(deficit|visit_open|cursor)", "D")
    tokens = cell_pins(core + r"\.(queue_balance|port_balance)", "D")
    balances = cell_pins(core + r"\.(queue_balance|port_balance)", "CK")
    refill = "[get_ports {queue_config* port_config*}]"
    if fixture == "scheduler-queue":
        heads = cell_pins(r"dut\.queues\.cached", "CK")
        depth = cell_pins(r"dut\.depth", "CK")
        append = f"[concat [get_ports publication*] {depth}]"
    else:
        heads = "[get_ports head*]"
        append = "[get_ports {append_* depth*}]"
    cursor = core + r"\.cursor"
    current = core + r"\.g_egress\[\d+\]\.visits\.current_valid"
    visit_storage = core + r"\.(deficit|visit_open)"
    position = cursor + "|" + current
    focused = {
        "cursor_feedback": f"-from {cell_pins(cursor, 'CK')} -to {cell_pins(position, 'D')}",
        "deficit_feedback": f"-from {cell_pins(visit_storage, 'CK')} -to {cell_pins(visit_storage, 'D')}",
    }
    if any(re.fullmatch(current, name) for name in nets):
        focused["current_valid_feedback"] = f"-from {cell_pins(current, 'CK')} -to {cell_pins(position, 'D')}"
    return {
        **focused,
        "head_choice_bind": f"-from [concat {heads} {balances}] -through {choice} -to {bound}",
        "append_visit": f"-from {append} -to {visit}",
        "debit_refill": f"-from [concat {heads} {balances} {refill}] -to {tokens}",
    }


def measure(case, fixture, top):
    path = case.path
    design = json.loads((path / "mapped.json").read_text())["modules"][top]
    scopes = focus_paths(design, fixture)
    report = []
    for name, endpoints in scopes.items():
        for delay in ("max", "min"):
            token = f"TM_{name}_{delay}"
            report.extend([
                f"puts {token}_BEGIN",
                f"report_checks {endpoints} -path_delay {delay} -group_path_count 1 "
                "-sort_by_slack -digits 5 -fields {slew capacitance fanout} -format full_clock_expanded",
                f"puts {token}_END",
            ])
    script = path / "timing.tcl"
    script.write_text((REFERENCE / "timing.tcl").read_text().replace(
        "puts TM_STA_DONE", "\n".join(report) + "\nputs TM_STA_DONE"))
    env = dict(os.environ, TM_LIBERTY=str(LIBERTY), TM_NETLIST=str(path / "mapped.v"),
               TM_TOP=top, TM_SDC=str(REFERENCE / "reference.sdc"))
    case.data["analysis_env"] = {key: env[key] for key in ("TM_LIBERTY", "TM_NETLIST", "TM_TOP", "TM_SDC")}
    step = execute(["sta", "-no_init", "-exit", script], path, "sta", 900, env=env)
    case.data["steps"].append(step)
    if step["result"] != "PASS":
        raise ValueError(step["first_failure"])
    log = output(step)
    measured = timing(log)
    for name in scopes:
        for delay in ("max", "min"):
            token = f"TM_{name}_{delay}"
            section = log.split(token + "_BEGIN", 1)[1].split(token + "_END", 1)[0]
            measured[f"{name}_{delay}"] = path_record(section)
    constant_outputs = {(name, index): bit for name, port in design["ports"].items()
                        if port["direction"] == "output"
                        for index, bit in enumerate(port["bits"]) if bit in ("0", "1")}
    mapped = mapped_measurements(path, top, constant_outputs=constant_outputs)
    if measured["registers"] != mapped["flops"] or measured["outputs"] != sum(mapped["outputs"].values()):
        raise ValueError("OpenSTA and mapping endpoint counts differ")
    return measured, mapped


def run_fixture(run, profile, fixture, original):
    case = Case(run, fixture)
    try:
        top = map_design(case, profile, fixture, original)
        measured, mapped = measure(case, fixture, top)
        passed = all(measured[f"data_{delay}"]["slack_ns"] >= 0 for delay in ("max", "min"))
        passed &= all(measured["electrical"][check]["met"] for check in ("max slew", "max capacitance"))
        case.finish("PASS" if passed else "FAIL", None if passed else "Data or electrical timing miss",
                    measurement="PASS", timing=measured, mapping=mapped,
                    netlist_sha256=sha(case.path / "mapped.v"))
    except (IndexError, KeyError, OSError, ValueError) as error:
        case.finish("TOOL_ERROR", str(error))
    return case.data.get("measurement") == "PASS"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--jobs", type=int, choices=range(1, 4), default=2)
    parser.add_argument("--fixture", choices=FIXTURES, action="append")
    parser.add_argument("--measure-only", action="store_true")
    parser.add_argument("--original", action="store_true")
    args = parser.parse_args()
    if sha(LIBERTY) != json.loads(Path(LOCKS[0]).read_text())["liberty"]["sha256"]:
        parser.error("Liberty differs from the validated lock")
    run = Run(ROOT / ".build/runs" / f"scheduler-sta-{args.profile}-{uuid4().hex[:8]}",
              args.profile, [*RTL, *HEADERS, *LOCKS, *FIXTURES.values(), __file__,
                             "dv/designer/scheduler_sources.py", "tools/queue_control_sta.py",
                             *(str(REFERENCE / name) for name in ("mapping.ys.in", "reference.sdc",
                                                                 "timing.tcl", "abc.constr", "abc-short.script"))])
    run.scope = "Scheduler and cached queue reference mapping and timing"
    run.versions["yosys"] = subprocess.check_output(["yosys", "-V"], text=True).strip()
    run.versions["opensta"] = subprocess.check_output(["sta", "-version"], text=True).strip()
    run.provenance["liberty_sha256"] = sha(LIBERTY)
    with ThreadPoolExecutor(args.jobs) as pool:
        measured = list(pool.map(lambda fixture: run_fixture(run, args.profile, fixture, args.original),
                                 args.fixture or FIXTURES))
    status = run.finish()
    return 0 if args.measure_only and all(measured) else status


if __name__ == "__main__":
    sys.exit(main())
