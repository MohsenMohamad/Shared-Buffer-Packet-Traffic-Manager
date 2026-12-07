#!/usr/bin/env python3
"""Run the designer scheduler lint, live UVM checks and exact replay."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import sys
from uuid import uuid4

from scheduler_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import Case, IGNORED, Run, completed, output, sha
from frontend import read_sources

HERE = "dv/designer"
UVM = ROOT / ".deps/src/uvm/src"
TOP = "tm_scheduler_smoke_tb"
WAIVERS = f"{HERE}/multi_egress_scheduler.vlt"
ASSERTIONS = [f"{HERE}/tm_{name}_assertions.sv" for name in ("scheduler", "drr")]
BENCH = [f"{HERE}/tm_scheduler_smoke_{name}.sv" for name in ("types", "pkg", "tb")]
BENCH_HEADERS = [f"{HERE}/tm_scheduler_smoke_{name}.svh"
                 for name in ("model", "monitor", "scoreboard", "test")]
FAULTS = ("SLOT_MISSING", "SLOT_DUPLICATE", "SLOT_DESTINATION",
          "PARK_CAUSE", "VISIT_POSITION", "PARK_PEER_PRIORITY", "PARK_SAVED_CREDIT")
PROBES = {
    "empty_beat": "scheduler_legal_beat",
    "early_final": "scheduler_legal_frame_final",
    "busy_disable": "scheduler_idle_run_disable",
}


def build(run, profile, jobs, lint_only):
    lint = Case(run, "lint")
    verilator = lint.execute([
        "verilator", "--lint-only", "-Wall", "--assert", "-DTM_QUEUE_ASSERTIONS",
        "--top-module", "tm_scheduler", f"-GPROFILE={profile}", f"-I{INCLUDE}",
        WAIVERS, *RTL, *ASSERTIONS,
    ], stem="verilator")
    slang = lint.execute(["yosys", "-Q", "-T", "-p",
                          read_sources(RTL, "tm_scheduler", [INCLUDE], params={"PROFILE": profile})],
                         stem="slang")
    failure = next((step for step in (verilator, slang) if step["result"] != "PASS"), None)
    if failure:
        lint.finish(failure["result"], failure["first_failure"])
        return None
    if re.search(r"(?im)^\s*(warning|error):", output(slang)):
        lint.finish("FAIL", "Slang diagnostic")
        return None
    lint.finish("PASS")
    if lint_only:
        return None
    case = Case(run, "uvm-build")
    obj = case.path / "obj"
    step = case.execute([
        "verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
        "+define+UVM_NO_DPI", "-DTM_QUEUE_ASSERTIONS", f"-DTM_SCHEDULER_SMOKE_PROFILE={profile}",
        "--top-module", TOP, f"-I{INCLUDE}", f"-I{HERE}", f"-I{UVM}", "--build-jobs", str(jobs),
        "--output-groups", "4", "--output-split", "20000", "--output-split-cfuncs", "500",
        "-CFLAGS", "-O0", "--Mdir", obj, UVM / "uvm_pkg.sv", *RTL, *ASSERTIONS, *BENCH,
    ], timeout=900, stem="compile")
    status, reason = step["result"], step["first_failure"]
    if status == "PASS" and IGNORED.search(output(step)):
        status, reason = "UNSUPPORTED", "Simulator ignored a required construct"
    binary = obj / f"V{TOP}"
    if status == "PASS" and not binary.is_file():
        status, reason = "TOOL_ERROR", "Missing simulator"
    case.finish(status, reason)
    return binary if status == "PASS" else None


def simulate(run, binary, name, seed=17, args=(), assertion=None):
    case = Case(run, name, seed)
    step = case.execute([binary, f"+seed={seed}", "+UVM_NO_RELNOTES", *args],
                        cwd=case.path, timeout=120, stem="simulate")
    if assertion:
        detected = step["returncode"] not in (None, 0) and re.search(
            rf"Assertion failed in [^\n]*\.{assertion}(?:[:\s]|$)", output(step))
        status = "PASS" if detected else "FAIL"
        return case.finish(status, None if detected else f"Missing assertion {assertion}",
                           intended_detector=assertion)
    status, reason = completed(step, "SCHEDULER_UVM_COMPLETE")
    return case.finish(status, reason)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--jobs", type=int, choices=range(1, 9), default=2)
    parser.add_argument("--lint-only", action="store_true")
    args = parser.parse_args()
    verilator = Path(shutil.which("verilator") or "/")
    if not verilator.is_relative_to(ROOT / ".tools/install"):
        parser.error("activate the prepared Verilator installation")
    path = ROOT / ".build/runs" / f"scheduler-designer-{args.profile}-{uuid4().hex[:8]}"
    run = Run(path, args.profile, [*RTL, *HEADERS, *LOCKS, *BENCH, *BENCH_HEADERS, *ASSERTIONS,
                                   WAIVERS, __file__, f"{HERE}/scheduler_sources.py"])
    run.scope = "Production scheduler designer smoke"
    run.versions["yosys"] = subprocess.check_output(["yosys", "-V"], text=True).strip()
    run.versions["verilator"] = subprocess.check_output([verilator, "--version"], text=True).strip()
    run.versions["uvm_pkg_sha256"] = sha(UVM / "uvm_pkg.sv")
    binary = build(run, PROFILES[args.profile], args.jobs, args.lint_only)
    if args.lint_only:
        return run.finish()
    if binary is None:
        Case(run, "simulation").finish("NOT_RUN", "Build failed")
        return run.finish()

    stimulus, trace = path / "seed-17-stimulus.hex", path / "seed-17-observed.hex"
    if simulate(run, binary, "seed-17", args=(f"+stimulus_out={stimulus}", f"+observed_out={trace}")):
        simulate(run, binary, "seed-17-replay", args=(f"+stimulus_in={stimulus}", f"+observed_in={trace}"))
    else:
        Case(run, "seed-17-replay", 17).finish("NOT_RUN", "Original seed 17 failed")
    for seed in (31, 53):
        simulate(run, binary, f"seed-{seed}", seed)
    simulate(run, binary, "directed", args=("+directed_only",))
    for fault in FAULTS:
        simulate(run, binary, fault.lower(), args=("+directed_only", f"+fault={fault}"))
    for probe, assertion in PROBES.items():
        simulate(run, binary, f"{probe}-neighbor", args=(f"+neighbor={probe}",))
        simulate(run, binary, probe, args=(f"+probe={probe}",), assertion=assertion)
    return run.finish()


if __name__ == "__main__":
    sys.exit(main())
