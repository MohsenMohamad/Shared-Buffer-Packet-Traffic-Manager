#!/usr/bin/env python3
"""Trusted exporter and scoped execution entry for the Make registrations."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DV = HERE.relative_to(ROOT)
BASE = "8405a5b196d5d8ab932d26791fcc757e070aef30"
ORIGINAL_FREEZE = "6abf05aebdeaba6140496a92c2dae546dd1f9d08"
FREEZE_ANCHOR = "cae6a7f8e13a8438cdbf6d47d29a7c8566eeffee"
PROJECTION_BLOB = "3520c6fb3e2324fde74139d61374d41cde074991"


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT, *args])


def pinned_bytes(path, blob, revision):
    identity = git("rev-parse", f"{revision}:{path}").decode().strip()
    if identity != blob:
        raise ValueError(f"Unexpected original blob: {path}")
    contents = git("cat-file", "blob", identity)
    git_header = f"blob {len(contents)}\0".encode()
    if hashlib.sha1(git_header + contents).hexdigest() != blob:
        raise ValueError(f"Incorrect Git payload: {path}")
    return contents


def write_file(projection, path, contents):
    if path.is_absolute() or ".." in path.parts:
        raise ValueError(f"Escaped projection input: {path}")
    target = projection / path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(contents)


def project_sources(projection, commit):
    manifest_path = DV / "projection.json"
    git("merge-base", "--is-ancestor", FREEZE_ANCHOR, commit)
    manifest_bytes = pinned_bytes(manifest_path, PROJECTION_BLOB, FREEZE_ANCHOR)
    manifest = json.loads(manifest_bytes)
    if manifest["main"] != BASE or git("show", f"{commit}:{manifest_path}") != manifest_bytes:
        raise ValueError("Projection inputs differ from the committed freeze")
    for item in manifest["files"]:
        path = Path(item["path"])
        contents = pinned_bytes(path, item["blob"], BASE)
        if item["lines"] != "all":
            lines = contents.splitlines(keepends=True)
            fragments = []
            for selection in item["lines"].split(","):
                first, last = map(int, (selection if "-" in selection else f"{selection}-{selection}").split("-"))
                if not 1 <= first <= last <= len(lines):
                    raise ValueError(f"Invalid frozen lines for {path}")
                fragments.extend(lines[first-1:last])
            contents = b"".join(fragments)
        if hashlib.sha256(contents).hexdigest() != item["projected_sha256"]:
            raise ValueError(f"Unexpected reviewed bytes for {path}")
        write_file(projection, path, contents)
    write_file(projection, Path("projection.json"), manifest_bytes)

    # Only the new TM18 tooling and DV subtree is copied from the candidate
    # revision. No path resolution or recursive scan of the checkout occurs.
    source_hashes = {}
    names = git("ls-tree", "-r", "-z", commit, "--", str(DV)).split(b"\0")
    for entry in filter(None, names):
        header, encoded_path = entry.split(b"\t", 1)
        mode, kind, identity = header.decode().split()
        path = Path(os.fsdecode(encoded_path))
        if mode not in {"100644", "100755"} or kind != "blob" or not path.is_relative_to(DV):
            raise ValueError(f"Unexpected DV path: {path}")
        contents = git("cat-file", "blob", identity)
        write_file(projection, path, contents)
        source_hashes[str(path)] = hashlib.sha256(contents).hexdigest()
    source_record = {"base": BASE, "freeze": ORIGINAL_FREEZE, "freeze_anchor": FREEZE_ANCHOR,
                     "projection_blob": PROJECTION_BLOB, "candidate": commit, "dv_sha256": source_hashes}
    write_file(projection, Path("source-identity.json"), (json.dumps(source_record, indent=2) + "\n").encode())


def prepare(args):
    commit = git("rev-parse", "HEAD").decode().strip()
    if args.projection:
        projection = args.projection.resolve()
        if projection == ROOT:
            raise ValueError("Projection must be separate from the checkout")
        projection.mkdir(parents=True)
    else:
        runs = ROOT / ".build/tm18-projections"
        runs.mkdir(parents=True, exist_ok=True)
        projection = Path(tempfile.mkdtemp(prefix=f"{commit[:12]}-", dir=runs))
    project_sources(projection, commit)
    safe_path = "/usr/local/bin:/usr/bin:/bin"
    env = {"PATH": safe_path, "PYTHONPATH": str(projection / "tools"), "LANG": "C.UTF-8"}
    subprocess.run([sys.executable, "-B", projection / DV / "stage_locked_tools.py",
                    args.installation.resolve() if args.installation else ROOT],
                   cwd=projection, env=env, check=True)
    prefix = projection / ".tools/install"
    sysroot = projection / ".tools/sysroot"
    env.update({
        "PATH": f"{prefix / 'bin'}:{prefix / 'cmake/bin'}:{safe_path}",
        "PYTHONPATH": ":".join(str(prefix / path) for path in ("share/python3", "share/yosys/python3", "share/yosys")),
        "LD_LIBRARY_PATH": f"{prefix / 'lib'}:{sysroot / 'usr/lib/x86_64-linux-gnu'}",
        "TCL_LIBRARY": str(sysroot / "usr/share/tcltk/tcl8.6"),
        "UVM_HOME": str(projection / ".deps/src/uvm"),
        "VERILATOR_ROOT": str(prefix / "share/verilator"),
        "CXX": "/usr/bin/g++-14" if Path("/usr/bin/g++-14").is_file() else "/usr/bin/g++",
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_SYSTEM": "/dev/null",
    })
    for command in (["init", "-q"], ["add", "--", "."],
                    ["-c", "user.name=Projection", "-c", "user.email=projection@localhost",
                     "commit", "-qm", f"Scope TM18 at {commit}"]):
        subprocess.run(["git", *command], cwd=projection, env=env, check=True)
    print(f"TM18 projection {projection} for {commit}", flush=True)
    doctor_script = (
        "import sys; sys.path.insert(0, 'tools'); from doctor import qualify; "
        "from evidence import Run; r=Run('.build/runs/tm18-doctor'); qualify(r); sys.exit(r.finish())"
    )
    subprocess.run([sys.executable, "-B", "-c", doctor_script],
                   cwd=projection, env=env, check=True)
    return subprocess.call([sys.executable, "-B", projection / DV / "run_fixture.py",
                            "fixture", "--jobs", str(args.jobs), *args.fixture_args],
                           cwd=projection, env=env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("route", choices=("multi-egress-ingress-preparation", "multi-egress-ingress-candidate"))
    parser.add_argument("--jobs", type=int, default=2, choices=range(1, 17))
    parser.add_argument("--projection", type=Path)
    parser.add_argument("--installation", type=Path)
    parser.add_argument("--candidate-revision")
    args, fixture_args = parser.parse_known_args()
    if args.route == "multi-egress-ingress-candidate":
        print("NOT_RUN: production ingress binding is reserved for TM20")
        return 64
    args.fixture_args = fixture_args
    try:
        return prepare(args)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        print(f"TM18 preparation infrastructure failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
