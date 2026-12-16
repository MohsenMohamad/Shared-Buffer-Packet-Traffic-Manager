#!/usr/bin/env python3
"""Run the TM18 sealed SV fixtures from an already validated public projection."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PREFIX = ".tools/install"
DV = "dv/ingress_preparation"
PROJECTED_MAIN = "8405a5b196d5d8ab932d26791fcc757e070aef30"
DV_SOURCES = (
    "ingress_raw_pkg.sv",
    "ingress_policy_pkg.sv",
    "ingress_oracle_pkg.sv",
    "ingress_fixture_pkg.sv",
    "ingress_trace_if.sv",
    "ingress_uvm_pkg.sv",
    "ingress_fixture_top.sv",
)
ROTATION_FAULTS = (
    "missing_sample", "duplicate_sample", "mixed_edge", "wrong_prefix",
    "wrong_cursor", "duplicate_rank", "bypass", "bad_data", "bad_link",
    "bad_mark", "bad_publish_time", "phantom_grant", "double_release",
    "status_reorder", "stale_reset", "nonempty", "disable_rank",
)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def validate_projection():
    marker = ROOT / "projection.json"
    reference = HERE / "projection.json"
    if not marker.is_file() or marker.read_bytes() != reference.read_bytes():
        raise ValueError("Use the separately staged public projection")
    manifest = json.loads(reference.read_text())
    if manifest["main"] != PROJECTED_MAIN:
        raise ValueError("Unexpected main pin")
    projected_paths = []
    for record in manifest["files"]:
        path = ROOT / record["path"]
        if path.resolve() != path or digest(path) != record["projected_sha256"]:
            raise ValueError(f"Projected bytes or location changed: {record['path']}")
        projected_paths.append(record["path"])
    preflight = ROOT / ".build/runs/tm18-doctor"
    if json.loads((preflight / "summary.json").read_text())["result"] != "PASS":
        raise ValueError("Scoped doctor must pass before simulation")
    version_manifest = json.loads((preflight / "versions/manifest.json").read_text())
    for path in projected_paths:
        if version_manifest["source_digests"].get(path) != digest(ROOT / path):
            raise ValueError(f"Doctor snapshot differs: {path}")
    return [*projected_paths, "projection.json", DV]


def installed_environment():
    env = {
        "PATH": f"{ROOT / PREFIX / 'bin'}:/usr/local/bin:/usr/bin:/bin",
        "LD_LIBRARY_PATH": f"{ROOT / PREFIX / 'lib'}:{ROOT / '.tools/sysroot/usr/lib/x86_64-linux-gnu'}",
        "UVM_HOME": str(ROOT / ".deps/src/uvm"),
        "VERILATOR_ROOT": str(ROOT / PREFIX / "share/verilator"),
        "CXX": "/usr/bin/g++",
        "LANG": "C.UTF-8",
    }
    os.environ.clear()
    os.environ.update(env)


def requested_fixtures(args, root):
    for profile in args.profile:
        if args.scenario or args.fault or args.replay:
            scenario = args.scenario or "rotation"
            yield profile, scenario, args.fault, args.replay
            continue
        path = root / f"p{profile}-rotation" / "sample.hex"
        yield profile, "rotation", None, None
        yield profile, "rotation", None, path
        yield profile, "cleanup", None, None
        yield profile, "epoch", None, None
        if profile == 1:
            yield profile, "defer", None, None
        for fault in ROTATION_FAULTS:
            yield profile, "rotation", fault, None
        yield profile, "cleanup", "skip_cleanup", None
        if profile == 0:
            yield profile, "cleanup", "late_cleanup", None
            yield profile, "isolated_immediate", None, None
            yield profile, "isolated_defer", None, None


def run_preparation(args):
    paths = validate_projection()
    os.chdir(ROOT)
    installed_environment()
    sys.path.insert(0, str(ROOT / "tools"))
    from evidence import Case, Run, completed, output

    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    run = Run(ROOT / ".build/runs" / f"tm18-fixture-{stamp}", "component", source_paths=paths)
    run.scope = "Independent TM18 sealed fixtures. Full preparation and production remain open."
    versions = ROOT / ".build/runs/tm18-doctor/versions/manifest.json"
    run.versions.update(json.loads(versions.read_text())["tool_versions"])
    build = Case(run, "build")
    uvm = ROOT / ".deps/src/uvm/src"
    hardware_declarations = "rtl/include/multi_egress/tm_multi_fixed.sv"
    sources = [str(uvm / "uvm_pkg.sv"), hardware_declarations,
               *(f"{DV}/{source}" for source in DV_SOURCES)]
    obj = build.path / "obj"
    binary = obj / "Vingress_fixture_top"
    step = build.execute(
        ["verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
         "--top-module", "ingress_fixture_top", "--Mdir", obj, "-j", "4", "-MAKEFLAGS", "OPT_FAST=-O0", "-DUVM_NO_DPI",
         f"-I{uvm}", f"-I{DV}", *sources],
        timeout=600,
    )
    if step["result"] != "PASS" or not binary.is_file():
        build.finish(step["result"] if step["result"] != "PASS" else "FAIL",
                     step["first_failure"] or "Missing fixture binary")
        return run.finish()
    build.finish("PASS", source_set=sources)
    for profile, scenario, fault, replay in requested_fixtures(args, run.path):
        name = f"p{profile}-{scenario}" + (f"-{fault}" if fault else "-replay" if replay else "")
        case = Case(run, name, seed=17)
        trace = case.path / "sample.hex"
        argv = [str(binary), f"+profile={profile}", f"+scenario={scenario}",
                "+verilator+seed+17", f"+record={trace}"]
        if fault:
            argv.append(f"+fault={fault}")
        if replay:
            argv.append(f"+replay={replay}")
        simulation = case.execute(argv, timeout=30)
        verdict, reason = completed(simulation, "TM18_FIXTURE_PASS")
        if verdict == "PASS" and (not trace.is_file() or not trace.stat().st_size):
            verdict, reason = "FAIL", "Missing sampled trace"
        if verdict == "PASS":
            for line in output(simulation).splitlines():
                if any(tag in line for tag in ("[TM18_BINS]", "[TM18_DETECTOR]", "[TM18_REPLAY_EXACT]", "[TM18_POLICY]")):
                    print(line, flush=True)
        case.finish(verdict, reason, parameters={"scenario": scenario, "profile": profile, "fault": fault},
                    artifacts={"observations": str(trace)})
    return run.finish()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("route", choices=("fixture", "candidate"))
    parser.add_argument("--candidate-revision")
    parser.add_argument("--profile", action="append", type=int, choices=(0, 1))
    parser.add_argument("--scenario", choices=("rotation", "cleanup", "defer", "epoch", "isolated_immediate", "isolated_defer"))
    parser.add_argument("--fault")
    parser.add_argument("--replay", type=Path)
    args = parser.parse_args()
    if args.route == "candidate":
        print("NOT_RUN: production binding and candidate source list are unavailable")
        return 64
    args.profile = args.profile or [0, 1]
    if args.replay:
        args.replay = args.replay.resolve()
    try:
        return run_preparation(args)
    except (OSError, ValueError, KeyError) as exc:
        print(f"TOOL_ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
