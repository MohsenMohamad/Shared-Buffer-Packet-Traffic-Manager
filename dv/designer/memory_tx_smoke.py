#!/usr/bin/env python3
"""Run memory/TX designer lint, live SV/UVM checks and exact replay."""
import argparse
from pathlib import Path
import re
import sys
from uuid import uuid4

from memory_tx_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import Case, IGNORED, Run, completed, output, sha
from frontend import read_sources

HERE = "dv/designer"
UVM = ROOT / ".deps/src/uvm/src"
TOP = "tm_memory_tx_smoke_tb"
WAIVERS = f"{HERE}/multi_egress_memory_tx.vlt"
ASSERTIONS = f"{HERE}/tm_memory_tx_assertions.sv"
SOURCES = [f"{HERE}/tm_memory_tx_smoke_{part}.sv" for part in ("types", "pkg", "tb")]
BENCH_HEADERS = [f"{HERE}/tm_memory_tx_smoke_{part}.svh"
                 for part in ("model", "monitor", "scoreboard", "test")]
PROBES = {"ram_collision": "tm_ram_distinct_ports", "bad_append": "tm_append_committed_write"}


def lint(run, profile, latency):
    params = {"PROFILE": profile, "MEM_RD_LATENCY": latency}
    for top in ("tm_memory_tx_pooled", "tm_memory_tx_system", "tm_payload_store"):
        case = Case(run, "lint-" + top)
        verilator = case.execute([
            "verilator", "--lint-only", "-Wall", "--top-module", top, f"-I{INCLUDE}", WAIVERS,
            *(f"-G{key}={value}" for key, value in params.items()), *RTL,
        ], stem="verilator")
        slang = case.execute(["yosys", "-Q", "-T", "-p",
                              read_sources(RTL, top, [INCLUDE], params=params)], stem="slang")
        if any(step["result"] != "PASS" for step in (verilator, slang)):
            case.finish("TOOL_ERROR", "Verilator or Slang elaboration failed")
        elif re.search(r"(?im)^\s*(warning|error):", output(slang)):
            case.finish("FAIL", "Slang diagnostic")
        else:
            case.finish("PASS")


def build(run, profile, latency, mode, jobs):
    case = Case(run, mode + "-uvm-build")
    obj = case.path / "obj"
    flags = ["-DTM_SMOKE_STANDALONE"] if mode == "standalone" else []
    step = case.execute([
        "verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
        "+define+UVM_NO_DPI", f"-DTM_SMOKE_PROFILE={profile}", f"-DTM_SMOKE_LATENCY={latency}",
        *flags, "--top-module", TOP, f"-I{INCLUDE}", f"-I{HERE}", f"-I{UVM}", "--build-jobs", str(jobs),
        "--output-groups", "4", "--output-split", "20000", "--output-split-cfuncs", "500",
        "-CFLAGS", "-O0", "--Mdir", obj, UVM / "uvm_pkg.sv", *RTL, ASSERTIONS, *SOURCES,
    ], timeout=900, stem="compile")
    status, reason = step["result"], step["first_failure"]
    binary = obj / f"V{TOP}"
    if status == "PASS" and IGNORED.search(output(step)):
        status, reason = "UNSUPPORTED", "Simulator ignored a required construct"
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
        return case.finish("PASS" if detected else "FAIL",
                           None if detected else f"Missing assertion {assertion}",
                           intended_detector=assertion)
    status, reason = completed(step, "MEMORY_TX_SMOKE_COMPLETE")
    return case.finish(status, reason)


def verify(run, binary, mode):
    stimulus, trace = (run.path / f"{mode}-seed-17-{kind}.hex" for kind in ("stimulus", "observed"))
    if simulate(run, binary, mode + "-seed-17",
                args=(f"+stimulus_out={stimulus}", f"+observed_out={trace}")):
        simulate(run, binary, mode + "-seed-17-replay",
                 args=(f"+stimulus_in={stimulus}", f"+observed_in={trace}"))
    else:
        Case(run, mode + "-seed-17-replay", 17).finish("NOT_RUN", "Original seed 17 failed")
    for seed in (31, 53):
        simulate(run, binary, f"{mode}-seed-{seed}", seed)
    for probe, assertion in PROBES.items():
        simulate(run, binary, mode + "-legal-" + probe, args=(f"+neighbor={probe}",))
        simulate(run, binary, mode + "-" + probe, args=(f"+probe={probe}",), assertion=assertion)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--latency", type=int, choices=(1, 2), required=True)
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--mode", choices=("composed", "standalone"), action="append")
    parser.add_argument("--lint-only", action="store_true")
    args = parser.parse_args()
    profile = PROFILES[args.profile]
    path = ROOT / ".build/runs" / f"memory-tx-designer-{args.profile}-{args.latency}-{uuid4().hex[:8]}"
    run = Run(path, args.profile, [*RTL, *HEADERS, *LOCKS, *SOURCES, *BENCH_HEADERS,
                                  ASSERTIONS, WAIVERS, __file__, f"{HERE}/memory_tx_sources.py"])
    run.scope = f"Production memory/TX designer smoke, latency {args.latency}"
    run.versions["uvm_pkg_sha256"] = sha(UVM / "uvm_pkg.sv")
    lint(run, profile, args.latency)
    if not args.lint_only:
        for mode in args.mode or ("composed", "standalone"):
            binary = build(run, profile, args.latency, mode, args.jobs)
            if binary:
                verify(run, binary, mode)
            else:
                Case(run, mode + "-simulation").finish("NOT_RUN", "Build failed")
    return run.finish()


if __name__ == "__main__":
    sys.exit(main())
