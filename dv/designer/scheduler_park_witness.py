"""Replay the DRR cursor drift and its effect on binding order."""
from pathlib import Path
import re

from scheduler_sources import HEADERS, INCLUDE, LOCKS, RTL, stage_original_rtl

SOURCE = "dv/designer/tm_scheduler_park_witness.sv"
TYPES = "dv/designer/tm_scheduler_smoke_types.sv"
TOP = Path(SOURCE).stem
ASSERTIONS = "dv/designer/tm_drr_assertions.sv"
SOURCES = [*RTL, *HEADERS, *LOCKS, TYPES, SOURCE, ASSERTIONS,
           "dv/designer/scheduler_sources.py", __file__]


def run_witness(run, profile, jobs, original):
    from evidence import Case, completed, output

    build = Case(run, "park-witness-build")
    obj = build.path / "obj"
    rtl, include = stage_original_rtl(build) if original else (RTL, INCLUDE)
    assertions = [] if original else ["-DTM_SCHEDULER_PARK_ASSERTIONS", ASSERTIONS]
    step = build.execute([
        "verilator", "--binary", "--timing", "--trace-vcd", "--trace-depth", "2", "--assert", "--timescale", "1ns/1ps",
        "-DTM_QUEUE_ASSERTIONS", f"-DTM_SCHEDULER_SMOKE_PROFILE={profile}",
        "--top-module", TOP, f"-I{include}", "--build-jobs", str(jobs), "--Mdir", obj,
        *rtl, TYPES, SOURCE, *assertions,
    ], timeout=300, stem="compile")
    if not build.finish(step["result"], step["first_failure"]):
        return
    for name, args in (("park-wrap", []), ("park-closed-neighbor", ["+neighbor"])):
        case = Case(run, name)
        step = case.execute([obj / f"V{TOP}", *args], cwd=case.path, stem="simulate")
        if original and not args:
            detected = step["returncode"] not in (0, None) and re.search(
                r"%Fatal:[^\n]*PARK_WITNESS_REPARK:", output(step))
            case.finish("PASS" if detected else "FAIL",
                        None if detected else "Original defect did not reach the expected detector",
                        intended_detector="PARK_WITNESS_REPARK", observed_rtl_defect=bool(detected))
            continue
        status, reason = completed(step, "PARK_WITNESS_COMPLETE")
        case.finish(status, reason)
    if not original:
        case = Case(run, "park-without-current-probe")
        step = case.execute([obj / f"V{TOP}", "+neighbor", "+force_without_current"],
                            cwd=case.path, stem="simulate")
        detector = "scheduler_park_cause"
        detected = step["returncode"] not in (0, None) and re.search(
            rf"Assertion failed in [^\n]*\.{detector}(?:[:\s]|$)", output(step))
        case.finish("PASS" if detected else "FAIL",
                    None if detected else f"Missing assertion {detector}",
                    intended_detector=detector)


if __name__ == "__main__":
    import argparse
    import subprocess
    import sys
    from uuid import uuid4

    from scheduler_sources import PROFILES

    root = Path(__file__).resolve().parents[2]
    sys.path.insert(0, str(root / "tools"))
    from evidence import Run

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--original", action="store_true")
    args = parser.parse_args()
    path = root / ".build/runs" / f"scheduler-park-{args.profile}-{uuid4().hex[:8]}"
    run = Run(path, args.profile, SOURCES)
    run.scope = "DRR cursor and external arbitration witness"
    run.versions["verilator"] = subprocess.check_output(["verilator", "--version"], text=True).strip()
    run_witness(run, PROFILES[args.profile], args.jobs, args.original)
    sys.exit(run.finish())
