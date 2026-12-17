#!/usr/bin/env python3
"""Run the TM18 sealed SV fixtures from an already validated public projection."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
from datetime import datetime, timezone
import hashlib
import json
import os
import shutil
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PREFIX = ".tools/install"
DV = "dv/ingress_preparation"
PROJECTED_MAIN = "8405a5b196d5d8ab932d26791fcc757e070aef30"
DV_SOURCES = (
    "ingress_raw_pkg.sv",
    "ingress_e2e_pkg.sv",
    "ingress_packet_observe_if.sv",
    "ingress_physical_sink_if.sv",
    "ingress_policy_pkg.sv",
    "ingress_oracle_pkg.sv",
    "ingress_fixture_pkg.sv",
    "ingress_live_fixture_pkg.sv",
    "ingress_stream_if.sv",
    "ingress_trace_if.sv",
    "ingress_signal_fixture.sv",
    "ingress_uvm_pkg.sv",
    "ingress_fixture_top.sv",
)
WORKLOADS = ("mixed", "scarcity", "malformed", "contention", "reset_reuse")
SUPPLEMENTAL_WORKLOAD = "closure_hazards"
RANDOM_WORKLOADS = (*WORKLOADS, SUPPLEMENTAL_WORKLOAD)
TARGETED_WORKLOADS = {
    "targeted_ecn_directed": (17,),
    "targeted_ecn_random": (17, 53),
    "targeted_dynamic_directed": (17,),
    "targeted_dynamic_random": (17, 53),
    "targeted_admission_directed": (17,),
    "targeted_admission_random": (17, 53),
    "targeted_reset_directed": (17,),
    "targeted_reset_random": (17, 53),
    "targeted_overlap_directed": (17,),
    "targeted_overlap_random": (17, 53),
}
RANDOM_COVERAGE_WORKLOADS = (
    *RANDOM_WORKLOADS, "targeted_ecn_random", "targeted_dynamic_random", "targeted_admission_random",
    "targeted_reset_random", "targeted_overlap_random",
)
SEEDS = (17, 31, 53, 71, 97, 131, 193, 257)

ROTATION_FAULTS = (
    "missing_sample", "duplicate_sample", "mixed_edge", "wrong_prefix",
    "wrong_cursor", "duplicate_rank", "bypass", "bad_data", "bad_link",
    "bad_mark", "bad_publish_time", "phantom_grant", "double_release",
    "status_reorder", "stale_reset", "nonempty", "disable_rank", "wrong_model_delta", "phantom_cleanup",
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
            yield profile, "arrival_defer", None, None
            yield profile, "prior_arrival_defer", None, None


def run_preparation(args):
    paths = validate_projection()
    os.chdir(ROOT)
    installed_environment()
    sys.path.insert(0, str(ROOT / "tools"))
    from evidence import Case, Run, completed, output

    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    run = Run(ROOT / ".build/runs" / f"tm18-fixture-{stamp}", "component", source_paths=paths)
    run.scope = "TM18 directed fixtures and latency-independent live component workloads"
    versions = ROOT / ".build/runs/tm18-doctor/versions/manifest.json"
    run.versions.update(json.loads(versions.read_text())["tool_versions"])
    build = Case(run, "build")
    uvm = ROOT / ".deps/src/uvm/src"
    hardware_declarations = "rtl/include/multi_egress/tm_multi_fixed.sv"
    sources = [str(uvm / "uvm_pkg.sv"), hardware_declarations,
               *(f"{DV}/{source}" for source in DV_SOURCES)]
    if args.reuse_run is not None:
        prior_build = validated_checkpoint(args.reuse_run, sources, run.provenance, run.versions)
        binary = args.reuse_run / "build/obj/Vingress_fixture_top"
        build.finish("PASS", source_set=sources, artifacts={
            "source_manifest": str(args.reuse_run / "build/manifest.json"),
            "source_revision": prior_build["source_revision"],
            "native_binary": str(binary),
            "binary_sha256": digest(binary),
        })
    else:
        obj = build.path / "obj"
        binary = obj / "Vingress_fixture_top"
        step = build.execute(
            ["verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
             "--top-module", "ingress_fixture_top", "--Mdir", obj, "-j", str(args.jobs),
             "-MAKEFLAGS", "OPT_FAST=-O0", "-DUVM_NO_DPI",
             f"-I{uvm}", f"-I{DV}", *sources],
            timeout=600,
        )
        if step["result"] != "PASS" or not binary.is_file():
            build.finish(step["result"] if step["result"] != "PASS" else "FAIL",
                         step["first_failure"] or "Missing fixture binary")
            return run.finish()
        build.finish("PASS", source_set=sources, artifacts={
            "native_binary": str(binary),
            "binary_sha256": digest(binary),
        })
    for profile, scenario, fault, replay in (() if args.workload else requested_fixtures(args, run.path)):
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
    if not (args.workload or args.scenario or args.fault or args.replay):
        run_storage(run, args, Case, completed, output)
        for profile in args.profile:
            for workload in ("length_sweep", "abort_cancel", "abort_commit"):
                witness = Case(run, f"p{profile}-{workload}", seed=17)
                workload_pair(None, binary, witness, None, profile, workload, 17)
                if profile == 1 and workload == "length_sweep" and witness.data["result"] == "PASS":
                    run_passive_control(run, binary, witness, Case, completed, output)
        for profile in args.profile:
            sink = Case(run, f"p{profile}-physical-sink-equivalence")
            step = sink.execute([str(binary), f"+profile={profile}", "+physical_sink_equivalence"],
                                timeout=30)
            verdict, reason = completed(step, "TM18_SINK_PASS")
            sink.finish(verdict, reason, parameters={"profile": profile})
        run_extra_witnesses(run, args, Case, completed, output)
        run_responder_equivalence(run, args, Case, completed)
    if not args.directed_only and not (args.scenario or args.fault or args.replay):
        jobs = []
        workloads = [args.workload] if args.workload else (*RANDOM_WORKLOADS, *TARGETED_WORKLOADS)
        for profile in args.profile:
            for workload in workloads:
                seeds = [args.seed] if args.seed else TARGETED_WORKLOADS.get(workload, SEEDS)
                for seed in seeds:
                    name = f"p{profile}-{workload}-{seed}"
                    case = Case(run, name, seed=seed)
                    replay = None
                    if seed == 17 and workload in RANDOM_COVERAGE_WORKLOADS:
                        replay = Case(run, f"{name}-replay", seed=seed)
                    jobs.append((case, replay, profile, workload, seed))
        with ThreadPoolExecutor(max_workers=args.jobs) as workers:
            tasks = [workers.submit(workload_pair, args.reuse_run, binary, *job) for job in jobs]
            for task in tasks:
                task.result()
        if not (args.workload or args.seed):
            run_cross_observations(run, args, Case, completed, output)
    return run.finish()


def run_passive_control(run, binary, active, Case, completed, output):
    case = Case(run, "p1-passive-control", seed=17)
    replay_input = case.path / "active-control.hex"
    trace = case.path / "sample.hex"
    with gzip.open(active.data["artifacts"]["observations"], "rb") as prior:
        with replay_input.open("wb") as unsealed:
            shutil.copyfileobj(prior, unsealed)
    step = case.execute([str(binary), "+profile=1", "+workload=length_sweep",
                         "+verilator+seed+17", "+passive_control", f"+replay={replay_input}",
                         f"+record={trace}"], timeout=180)
    result, reason = completed(step, "TM18_REPLAY_EXACT")
    replay_input.unlink()
    if result == "PASS":
        for line in output(step).splitlines():
            if " [TM18_REPLAY_EXACT]" in line:
                print(line, flush=True)
    case.finish(result, reason, parameters={"profile": 1, "cold_replay": True},
                artifacts=seal(trace))


def run_extra_witnesses(run, args, Case, completed, output):
    rows = []
    oracle = ("ingress_policy_pkg.sv", "ingress_oracle_pkg.sv", "ingress_live_fixture_pkg.sv")
    lifecycle_cases = []
    for profile in args.profile:
        cases = ["reset_partial", "reset_completed", "reset_both", "reset_after_tail", "reset_draining",
                 "reset_publication_return", "defer_one_cell", "defer_two_cells", "abort_lifetimes", "abort_boundary_cancel",
                 "abort_first_commit", "abort_first_cancel", "abort_second_commit", "abort_second_cancel"]
        if profile == 0:
            cases.extend(("abort_third_commit", "abort_third_cancel", "abort_unrelated_first",
                          "abort_unrelated_second", "abort_unrelated_third",
                          "abort_third_boundary_commit", "abort_third_boundary_cancel"))
        for case in cases:
            lifecycle_cases.append((f"p{profile}-lifecycle-{case}", profile, None,
                                    [f"+profile={profile}", f"+audit={case}"]))
        for seed in (17, 53):
            name = f"p{profile}-reset-publication-random-{seed}"
            options = [f"+profile={profile}", "+audit=reset_publication_random", f"+verilator+seed+{seed}"]
            lifecycle_cases.append((name, profile, None, options))
            if seed == 17:
                lifecycle_cases.append((f"{name}-replay", profile, None, options))
    lifecycle_faults = {
        "early_service": "abort_first_commit", "late_service": "abort_first_commit",
        "missing_ram": "abort_first_commit", "phantom_append": "abort_first_commit",
        "omitted_append": "abort_second_commit", "early_cleanup": "abort_first_commit",
        "omitted_credit": "abort_first_commit", "duplicate_release": "abort_first_commit",
        "wrong_reclaim_delta": "abort_second_commit", "absent_trigger": "abort_first_commit",
    }
    if 1 in args.profile:
        for fault, case in lifecycle_faults.items():
            lifecycle_cases.append((f"p1-lifecycle-{fault}", 1, fault,
                                    ["+profile=1", f"+audit={case}", f"+fault={fault}"]))
    rows.append(("ingress_lifecycle_audit_top", (*oracle, "ingress_coverage_pkg.sv"),
                 "TM18_LIFECYCLE_AUDIT_PASS", lifecycle_cases, "observations"))
    if 0 in args.profile:
        rows.append(("ingress_cleanup_pair_top", oracle, "TM18_CLEANUP_PAIR_PASS", (
            ("p0-cleanup-limit-2", 0, None, ["+limit=2"]),
            ("p0-cleanup-limit-4", 0, "deadline", ["+limit=4"]),
            ("p0-cleanup-known-arrival", 0, "known_arrival", ["+limit=4", "+known_arrival"]),
        ), "observations"))
    resource_cases = [("p1-" + name, 1, None, ["+witness=" + name])
                      for name in ("dynamic_fit", "dynamic_scarce", "last_descriptor") if 1 in args.profile]
    if 1 in args.profile:
        resource_cases.append(("p1-status_capacity", 1, None, ["+witness=status_capacity", "+profile=1"]))
    if 0 in args.profile:
        resource_cases.extend(("p0-" + name, 0, None, ["+witness=" + name])
                              for name in ("last_cell", "status_capacity"))
    for profile in args.profile:
        for name in ("capture_exchange", "capture_decline"):
            resource_cases.append((f"p{profile}-{name}", profile, None,
                                   [f"+witness={name}", f"+profile={profile}"]))
        for fault in ("link", "owner"):
            resource_cases.append((f"p{profile}-cleanup-{fault}", profile, f"wrong_{fault}",
                                   ["+witness=capture_exchange", f"+profile={profile}",
                                    f"+cleanup_fault={fault}"]))
    for profile in args.profile:
        for overlap in range(4 if profile == 0 else 3):
            resource_cases.append((f"p{profile}-all_returns-{overlap}", profile, None,
                                   ["+witness=all_returns", f"+profile={profile}",
                                    f"+return_overlap={overlap}"]))
        for fault in ("missing", "duplicate"):
            resource_cases.append((f"p{profile}-all_returns-{fault}", profile, fault,
                                   ["+witness=all_returns", f"+profile={profile}",
                                    f"+return_fault={fault}"]))
    rows.append(("ingress_resource_top", oracle, "TM18_RESOURCE_PASS", resource_cases, "observations"))
    packet_cases = []
    packet_faults = ("early_bind", "reorder", "binding_meta", "missing_bind", "metadata", "misroute",
                     "hold", "bad_data", "duplicate", "early_last", "missing_last", "premature_reuse",
                     "drop", "stale_reset", "post_reset", "missing_trigger")
    for profile in args.profile:
        for fault in (None, *packet_faults):
            tag = f"p{profile}-packet" + (f"-{fault}" if fault else "")
            options = [f"+profile={profile}"]
            if fault:
                options.append(f"+fault={fault}")
            packet_cases.append((tag, profile, fault, options))
    rows.append(("ingress_e2e_top", ("ingress_e2e_pkg.sv",),
                 "TM18_E2E_PASS", packet_cases, "packet_observations"))

    for top, packages, success, cases, trace_key in rows:
        build = Case(run, top + "-build")
        obj = build.path / "obj"
        binary = obj / ("V" + top)
        sources = ["rtl/include/multi_egress/tm_multi_fixed.sv", f"{DV}/ingress_raw_pkg.sv",
                   *(f"{DV}/{name}" for name in packages), f"{DV}/{top}.sv"]
        step = build.execute(
            ["verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
             "--top-module", top, "--Mdir", obj, "-j", str(args.jobs),
             "-MAKEFLAGS", "OPT_FAST=-O0", *sources],
            timeout=300)
        if step["result"] != "PASS" or not binary.is_file():
            result = step["result"] if step["result"] != "PASS" else "FAIL"
            build.finish(result, step["first_failure"] or "Missing witness binary")
            continue
        build.finish("PASS", source_set=sources, artifacts={"binary_sha256": digest(binary)})
        for name, profile, fault, options in cases:
            random_coverage = "+audit=reset_publication_random" in options
            cold_replay = name.endswith("-replay")
            seed = int(name.removesuffix("-replay").split("-")[-1]) if random_coverage else None
            case = Case(run, name, seed=seed) if seed is not None else Case(run, name)
            params = {"profile": profile, "fault": fault}
            if random_coverage:
                params.update(random_coverage=True, cold_replay=cold_replay, seed=seed)
            trace = case.path / "sample.hex"
            argv = [str(binary), *options, f"+record={trace}"]
            replay_input = case.path / "baseline.hex"
            if cold_replay:
                baseline = run.path / name.removesuffix("-replay") / "sample.hex.gz"
                if not baseline.is_file():
                    case.finish("NOT_RUN", "Baseline did not complete", parameters=params)
                    continue
                with gzip.open(baseline, "rb") as source, replay_input.open("wb") as target:
                    shutil.copyfileobj(source, target)
                argv.append(f"+replay={replay_input}")
            step = case.execute(argv, timeout=120)
            replay_input.unlink(missing_ok=True)
            result, reason = completed(step, success)
            if result == "PASS" and cold_replay and "TM18_LIFECYCLE_REPLAY_EXACT" not in output(step):
                result, reason = "FAIL", "SV did not verify exact native replay"
            if result == "PASS" and (not trace.is_file() or trace.stat().st_size == 0):
                result, reason = "FAIL", "Missing witness trace"
            if result == "PASS":
                for line in output(step).splitlines():
                    if line.startswith("TM18_"):
                        print(line, flush=True)
            artifacts = seal(trace)
            if trace_key != "observations" and artifacts:
                artifacts[trace_key] = artifacts.pop("observations")
            case.finish(result, reason, parameters=params, artifacts=artifacts)


def run_responder_equivalence(run, args, Case, completed):
    top = "ingress_responder_top"
    build = Case(run, top + "-build")
    obj = build.path / "obj"
    binary = obj / ("V" + top)
    uvm = ROOT / ".deps/src/uvm/src"
    sources = [str(uvm / "uvm_pkg.sv"), "rtl/include/multi_egress/tm_multi_fixed.sv",
               f"{DV}/ingress_raw_pkg.sv", f"{DV}/ingress_live_fixture_pkg.sv",
               f"{DV}/ingress_responder_if.sv", f"{DV}/{top}.sv"]
    step = build.execute(
        ["verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
         "--top-module", top, "--Mdir", obj, "-j", str(args.jobs),
         "-MAKEFLAGS", "OPT_FAST=-O0", "-DUVM_NO_DPI", f"-I{uvm}", f"-I{DV}", *sources],
        timeout=600,
    )
    if step["result"] != "PASS" or not binary.is_file():
        verdict = step["result"] if step["result"] != "PASS" else "FAIL"
        build.finish(verdict, step["first_failure"] or "Missing responder test binary")
        return
    build.finish("PASS", source_set=sources, artifacts={"binary_sha256": digest(binary)})
    for profile in args.profile:
        for latency in (1, 2):
            item = Case(run, f"p{profile}-responder-equivalence-l{latency}")
            repeat = item.execute([str(binary), f"+profile={profile}", f"+latency={latency}"], timeout=45)
            result, reason = completed(repeat, "TM18_RESPONDER_EQUIVALENCE_PASS")
            item.finish(result, reason, parameters={"profile": profile, "latency": latency})


def run_storage(run, args, Case, completed, output):
    build = Case(run, "storage-build")
    obj = build.path / "obj"
    binary = obj / "Vingress_storage_top"
    sources = ["rtl/include/multi_egress/tm_multi_fixed.sv", f"{DV}/ingress_raw_pkg.sv",
               f"{DV}/ingress_storage_top.sv"]
    build_step = build.execute(
        ["verilator", "--binary", "--timing", "--assert", "--timescale", "1ns/1ps",
         "--top-module", "ingress_storage_top", "--Mdir", obj, "-j", str(args.jobs),
         "-MAKEFLAGS", "OPT_FAST=-O0", f"-I{DV}", *sources],
        timeout=300,
    )
    if build_step["result"] != "PASS" or not binary.is_file():
        result = build_step["result"] if build_step["result"] != "PASS" else "FAIL"
        build.finish(result, build_step["first_failure"] or "Missing storage fixture binary")
        return
    build.finish("PASS", source_set=sources, artifacts={"binary_sha256": digest(binary)})
    for profile in args.profile:
        for latency in (1, 2):
            for fault in (None, "wrong_slot", "missing_final", "stale_capture"):
                tag = f"p{profile}-storage-l{latency}" + (f"-{fault}" if fault else "")
                case = Case(run, tag)
                argv = [str(binary), f"+profile={profile}", f"+latency={latency}"]
                if fault:
                    argv.append(f"+storage_fault={fault}")
                simulation = case.execute(argv, timeout=30)
                result, reason = completed(simulation, "TM18_STORAGE_PASS")
                if result == "PASS":
                    for line in output(simulation).splitlines():
                        if line.startswith(("TM18_STORAGE_BINS", "TM18_STORAGE_DETECTOR")):
                            print(line, flush=True)
                case.finish(result, reason, parameters={"profile": profile, "latency": latency, "fault": fault})


def run_cross_observations(run, args, Case, completed, output):
    inputs = {profile: [] for profile in args.profile}
    for case in run.cases:
        data = case.data
        params = data.get("parameters", {})
        sample = data["artifacts"].get("observations")
        if (data["result"] == "PASS" and sample and not params.get("fault") and
                not params.get("cold_replay") and not data["test"].endswith("-replay")):
            inputs[params["profile"]].append({"observations": sample,
                                             "random": params.get("random_coverage", False) or
                                                       params.get("workload") in RANDOM_COVERAGE_WORKLOADS})
    build = Case(run, "component-cross-build")
    obj = build.path / "obj"
    binary = obj / "Vingress_cross_top"
    sources = ["rtl/include/multi_egress/tm_multi_fixed.sv", f"{DV}/ingress_raw_pkg.sv",
               f"{DV}/ingress_e2e_pkg.sv",
               f"{DV}/ingress_policy_pkg.sv", f"{DV}/ingress_oracle_pkg.sv",
               f"{DV}/ingress_coverage_pkg.sv", f"{DV}/ingress_live_fixture_pkg.sv",
               f"{DV}/ingress_cross_top.sv"]
    step = build.execute(
        ["verilator", "--binary", "--assert", "--top-module", "ingress_cross_top", "--Mdir", obj,
         "-j", str(args.jobs), "-MAKEFLAGS", "OPT_FAST=-O0", f"-I{DV}", *sources], timeout=300)
    if step["result"] != "PASS" or not binary.is_file():
        result = step["result"] if step["result"] != "PASS" else "FAIL"
        build.finish(result, step["first_failure"] or "Missing cross-observation reader")
        return
    build.finish("PASS", source_set=sources, artifacts={"binary_sha256": digest(binary)})
    for profile, records in inputs.items():
        case = Case(run, f"p{profile}-component-cross-observations")
        index = case.path / "trace-index.json"
        index.write_text(json.dumps(records, indent=2) + "\n")
        result = case.execute([sys.executable, "-B", HERE / "coverage_stream.py", binary,
                               index, case.path, profile], timeout=600)
        verdict, reason = completed(result, "TM18_FULL_CROSS_PASS")
        for line in output(result).splitlines():
            if line.startswith(("TM18_COMPONENT_HIT_COUNTS", "TM18_FULL_CROSS_DENOMINATORS")):
                print(line, flush=True)
            if (result["result"] == "PASS" and verdict in {"PASS", "FAIL"}
                    and line.startswith("TM18_FULL_CROSS_FAIL ")):
                verdict = "FAIL"
                reason = line.removeprefix("TM18_FULL_CROSS_FAIL ")
        report = case.path / "component-coverage.jsonl"
        artifacts = {"index": str(index)}
        if report.is_file():
            artifacts["coverage"] = str(report)
        elif verdict == "PASS":
            verdict, reason = "FAIL", "Missing mandatory coverage report"
        case.finish(verdict, reason, parameters={"profile": profile}, artifacts=artifacts)


def validated_checkpoint(root, sources, current, versions):
    if not root.is_relative_to(ROOT / ".build/runs"):
        raise ValueError("Checkpoint must come from this isolated projection")
    prior = json.loads((root / "build/manifest.json").read_text())
    if (prior["result"] != "PASS" or prior["source_set"] != sources or
            prior["dependency_digests"] != current["dependency_digests"] or
            prior["tool_versions"].get("verilator") != versions.get("verilator")):
        raise ValueError("Checkpoint build sources or tools differ")
    for path, sha in current["source_digests"].items():
        if path.endswith((".sv", ".svh")) and sha != prior["source_digests"].get(path):
            raise ValueError(f"Compiled input differs at {path}")
    binary = root / "build/obj/Vingress_fixture_top"
    signature = prior.get("artifacts", {}).get("binary_sha256")
    if not binary.is_file() or (signature and digest(binary) != signature):
        raise ValueError("Checkpoint executable is unavailable or changed")
    return prior


def seal(trace):
    if not trace.is_file():
        return {}
    sealed = trace.with_suffix(".hex.gz")
    identity = digest(trace)
    with trace.open("rb") as source, sealed.open("wb") as target:
        with gzip.GzipFile(fileobj=target, mode="wb", mtime=0) as compressor:
            shutil.copyfileobj(source, compressor)
    trace.unlink()
    return {"observations": str(sealed), "observation_sha256": identity}


def workload_pair(reuse, binary, baseline, replay, profile, workload, seed):
    from evidence import completed, output

    ref = baseline.path / "sample.hex"
    scheduled = [(baseline, False)]
    if replay:
        scheduled.append((replay, True))
    finished = []
    for case, cold in scheduled:
        params = {"profile": profile, "workload": workload, "seed": seed, "cold_replay": cold}
        trace = case.path / "sample.hex"
        origin = reuse / case.path.name if reuse else None
        reused = False
        if origin and (not cold or finished[0][4].get("verified_checkpoint_manifest")) and (origin / "manifest.json").is_file() and (origin / "sample.hex").is_file():
            past = json.loads((origin / "manifest.json").read_text())
            if past["result"] == "PASS" and past["parameters"] == params:
                shutil.copyfile(origin / "sample.hex", trace)
                for extension in ("stdout", "stderr"):
                    shutil.copyfile(origin / f"step0.{extension}", case.path / f"step0.{extension}")
                case.data["steps"] = past["steps"]
                artifacts = {"verified_checkpoint_manifest": str(origin / "manifest.json")}
                reused = True
        if reused:
            verdict, reason = "PASS", None
        elif cold and finished[0][1] != "PASS":
            verdict, reason = "NOT_RUN", "Baseline did not complete"
            artifacts = {}
        else:
            argv = [str(binary), f"+profile={profile}", f"+workload={workload}",
                    f"+verilator+seed+{seed}", f"+record={trace}"]
            if workload == SUPPLEMENTAL_WORKLOAD:
                argv.append(f"+closure_seed={seed}")
            if cold:
                argv.append(f"+replay={ref}")
            simulation = case.execute(argv, timeout=1200 if workload in TARGETED_WORKLOADS else 180)
            verdict, reason = completed(simulation, "TM18_WORKLOAD_PASS")
            artifacts = {}
            if verdict == "PASS":
                for line in output(simulation).splitlines():
                    if " [TM18_WORKLOAD]" in line or " [TM18_REPLAY_EXACT]" in line or " [TM18_LENGTH_SWEEP]" in line or " [TM18_ABORT_PREFIX]" in line:
                        print(line, flush=True)
            if verdict == "PASS" and (not trace.is_file() or not trace.stat().st_size):
                verdict, reason = "FAIL", "Missing live observation trace"
        finished.append((case, verdict, reason, params, artifacts, trace))
    for case, verdict, reason, params, artifacts, trace in finished:
        case.finish(verdict, reason, parameters=params, artifacts={**artifacts, **seal(trace)})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("route", choices=("fixture", "candidate"))
    parser.add_argument("--candidate-revision")
    parser.add_argument("--jobs", type=int, default=4, choices=range(1, 17))
    parser.add_argument("--workload", choices=(*RANDOM_WORKLOADS, *TARGETED_WORKLOADS, "length_sweep", "abort_cancel", "abort_commit"))
    parser.add_argument("--seed", type=int, choices=SEEDS)
    parser.add_argument("--directed-only", action="store_true")
    parser.add_argument("--reuse-run", type=lambda path: Path(path).resolve())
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
