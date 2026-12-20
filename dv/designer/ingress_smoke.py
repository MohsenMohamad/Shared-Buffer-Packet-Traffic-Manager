#!/usr/bin/env python3
"""Run the pinned ingress lint, composed designer checks and PERF-01."""
import argparse
from pathlib import Path
import re
import sys
from uuid import uuid4

from ingress_sources import HEADERS, INCLUDE, LOCKS, PROFILES, RTL, WAIVERS

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import Case, Run, completed, output
from frontend import read_sources

HERE = "dv/designer"
TOP = "tm_ingress_smoke_tb"
BENCHES = [f"{HERE}/tm_ingress_staging_probe.sv", f"{HERE}/{TOP}.sv"]
STAGING_CASES = (
    "abort-prefix", "abort-first-beat", "rejected-drain", "rejected-first-beat",
    "rejected-source-gap", "staging-wrap", "older-write-younger-abort",
    "reset-staged", "reset-cleanup", "staging-suffix-and-exchange", "abort-after-committed-prefix",
)


def lint(run, profile, latency):
    params = {"PROFILE": profile, "MEM_RD_LATENCY": latency}
    for top in ("tm_ingress", "tm_packet_datapath", "tm_packet_datapath_with_store"):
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


def simulate(run, binary, name, seed=17, args=()):
    case = Case(run, name, seed)
    step = case.execute([binary, f"+seed={seed}", *args], cwd=case.path, timeout=120,
                        stem="simulate")
    status, reason = completed(step, "INGRESS_SMOKE_COMPLETE")
    log = output(step)
    fatal = re.search(r"(?m)^.*%(?:Fatal: .*|Error: .*Assertion failed.*)", log)
    if fatal and status == "TOOL_ERROR":
        status, reason = "FAIL", fatal[0]
    measurements = [line for line in log.splitlines()
                    if line.startswith(("INGRESS_COUNTS", "INGRESS_STAGING_"))]
    return case.finish(status, reason, measurements=measurements)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--latency", type=int, choices=(1, 2), required=True)
    parser.add_argument("--jobs", type=int, default=2)
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--lint-only", action="store_true")
    selection.add_argument("--staging-only", action="store_true")
    args = parser.parse_args()
    profile = PROFILES[args.profile]
    path = ROOT / ".build/runs" / f"ingress-designer-{args.profile}-{args.latency}-{uuid4().hex[:8]}"
    run = Run(path, args.profile, [*RTL, *HEADERS, *LOCKS, WAIVERS, *BENCHES, __file__,
                                  f"{HERE}/ingress_sources.py"])
    run.scope = f"Production ingress and packet datapath at read latency {args.latency}"
    lint(run, profile, args.latency)
    if args.lint_only:
        return run.finish()

    case = Case(run, "composed-build")
    obj = case.path / "obj"
    step = case.execute([
        "verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
        "--top-module", TOP, f"-I{INCLUDE}", WAIVERS,
        f"-GPROFILE={profile}", f"-GMEM_RD_LATENCY={args.latency}",
        "-DTM_INGRESS_ASSERTIONS", "-DTM_POOL_ASSERTIONS",
        "--build-jobs", str(args.jobs), "--output-groups", "4",
        "-CFLAGS", "-O0", "--Mdir", obj, *RTL, *BENCHES,
    ], timeout=900, stem="compile")
    binary = obj / f"V{TOP}"
    if step["result"] != "PASS" or not binary.is_file():
        case.finish("TOOL_ERROR", step["first_failure"] or "Missing simulator")
        Case(run, "simulation").finish("NOT_RUN", "Build failed")
        return run.finish()
    case.finish("PASS")
    for scenario, name in enumerate(STAGING_CASES):
        simulate(run, binary, name, args=(f"+staging_case={scenario}",))
    if args.staging_only:
        return run.finish()
    replay = run.path / "seed-17-signature.txt"
    if simulate(run, binary, "seed-17", 17, (f"+replay_out={replay}",)):
        simulate(run, binary, "seed-17-replay", 17, (f"+replay_in={replay}",))
    else:
        Case(run, "seed-17-replay", 17).finish("NOT_RUN", "Original seed failed")
    for seed in (31, 53):
        simulate(run, binary, f"seed-{seed}", seed)
    if args.profile == "primary":
        for workload, name in enumerate(("60", "65", "1536", "mixed")):
            simulate(run, binary, "perf-" + name, args=(f"+workload={workload}",))
    return run.finish()


if __name__ == "__main__":
    sys.exit(main())
