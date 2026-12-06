#!/usr/bin/env python3
"""Run scoped Verilator lint and live SystemVerilog/UVM queue smoke."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import sys
from uuid import uuid4

from queue_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import IGNORED, Case, Run, completed, output, sha

HERE = "dv/designer"
UVM = ROOT / ".deps/src/uvm/src"
TOP = "tm_queue_smoke_tb"
BENCH = [f"{HERE}/tm_queue_smoke_{name}.sv" for name in ("types", "pkg", "tb")]
BENCH_HEADERS = [f"{HERE}/tm_queue_smoke_{name}.svh"
                 for name in ("model", "monitor", "scoreboard", "test")]
WAIVERS = f"{HERE}/multi_egress_queues.vlt"
FAULTS = ("BYPASS", "LOST_EXCHANGE", "WRONG_SUCCESSOR", "DROPPED_HIGH_LANE", "OWNERSHIP",
          "DISPATCH_RECORD", "STALE_METADATA", "ACTIVE_DRIFT", "STALL_COMMIT")
PROBES = {"duplicate": "queue_publication_fresh", "fields": "queue_publication_fields"}


def build(run, profile, jobs):
    case = Case(run, "verilator")
    lint = case.execute([
        "verilator", "--lint-only", "-Wall", "--assert", "-DTM_QUEUE_ASSERTIONS",
        "--top-module", "tm_queues", f"-GPROFILE={profile}", f"-I{INCLUDE}", WAIVERS, *RTL,
    ], stem="lint")
    if lint["result"] != "PASS":
        case.finish(lint["result"], lint["first_failure"])
        return None
    obj = case.path / "obj"
    compiled = case.execute([
        "verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
        "+define+UVM_NO_DPI", "-DTM_QUEUE_ASSERTIONS", f"-DTM_QUEUE_SMOKE_PROFILE={profile}",
        "--top-module", TOP, f"-I{INCLUDE}", f"-I{HERE}", f"-I{UVM}",
        "--build-jobs", str(jobs), "--output-groups", "4", "--output-split", "20000",
        "--output-split-cfuncs", "500", "-CFLAGS", "-O0", "--Mdir", obj,
        UVM / "uvm_pkg.sv", *RTL, *BENCH,
    ], timeout=900, stem="compile")
    status, reason = compiled["result"], compiled["first_failure"]
    if status == "PASS" and IGNORED.search(output(compiled)):
        status, reason = "UNSUPPORTED", "Simulator ignored a required construct"
    binary = obj / f"V{TOP}"
    if status == "PASS" and not binary.is_file():
        status, reason = "TOOL_ERROR", "Missing compiled simulator"
    case.finish(status, reason)
    return binary if status == "PASS" else None


def simulate(run, binary, name, seed=17, args=(), assertion=None):
    case = Case(run, name, seed)
    step = case.execute([binary, f"+seed={seed}", "+UVM_NO_RELNOTES", *args],
                        cwd=case.path, timeout=120, stem="simulate")
    if assertion:
        # Illegal-caller probes must terminate through the exact RTL assertion.
        detected = step["returncode"] not in (None, 0) and re.search(
            rf"Assertion failed in [^\n]*\.{assertion}(?:[:\s]|$)", output(step))
        status = "PASS" if detected else "FAIL"
        return case.finish(status, None if detected else f"Missing assertion {assertion}",
                           intended_detector=assertion)
    status, reason = completed(step, "QUEUE_UVM_COMPLETE")
    return case.finish(status, reason)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--jobs", type=int, choices=range(1, 9), default=2)
    args = parser.parse_args()
    executable = Path(shutil.which("verilator") or "/")
    if not executable.is_relative_to(ROOT / ".tools/install"):
        parser.error("activate the prepared Verilator installation")
    path = ROOT / ".build/runs" / f"queues-designer-{args.profile}-{uuid4().hex[:8]}"
    sources = [*RTL, *HEADERS, *LOCKS, *BENCH, *BENCH_HEADERS, WAIVERS,
               f"{HERE}/queue_sources.py", f"{HERE}/multi_egress_queues.py"]
    run = Run(path, args.profile, sources)
    run.versions["verilator"] = subprocess.check_output([executable, "--version"], text=True).strip()
    run.versions["uvm_pkg_sha256"] = sha(UVM / "uvm_pkg.sv")
    binary = build(run, PROFILES[args.profile], args.jobs)
    if binary is None:
        Case(run, "simulation").finish("NOT_RUN", "Build failed")
        return run.finish()

    stimulus = path / "seed-17-stimulus.hex"
    observed = path / "seed-17-observed.hex"
    if simulate(run, binary, "seed-17", args=(f"+stimulus_out={stimulus}", f"+observed_out={observed}")):
        simulate(run, binary, "seed-17-replay", args=(f"+stimulus_in={stimulus}", f"+observed_in={observed}"))
    else:
        Case(run, "seed-17-replay", 17).finish("NOT_RUN", "Original seed 17 failed")
    for seed in (31, 53):
        simulate(run, binary, f"seed-{seed}", seed)
    simulate(run, binary, "legal-neighbor", args=("+directed_only",))
    for fault in FAULTS:
        simulate(run, binary, fault.lower(), args=("+directed_only", f"+fault={fault}"))
    for probe, assertion in PROBES.items():
        simulate(run, binary, probe, args=(f"+probe={probe}",), assertion=assertion)
    return run.finish()


if __name__ == "__main__":
    sys.exit(main())
