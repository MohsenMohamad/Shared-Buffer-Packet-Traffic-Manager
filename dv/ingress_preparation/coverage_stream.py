#!/usr/bin/env python3
"""Transport approved sampled records to the SV coverage reader."""
import errno
import gzip
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time


def stream(process, fifo, source):
    while process.poll() is None:
        try:
            descriptor = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)
            break
        except OSError as error:
            if error.errno != errno.ENXIO:
                raise
            time.sleep(0.005)
    else:
        raise ValueError("SV coverage reader ended before consuming its trace")
    os.set_blocking(descriptor, True)
    opener = gzip.open if source.suffix == ".gz" else open
    with os.fdopen(descriptor, "wb") as target, opener(source, "rb") as data:
        shutil.copyfileobj(data, target)


def main(binary, manifest, directory, profile):
    directory = Path(directory)
    records = json.loads(Path(manifest).read_text())
    inputs = []
    for index, entry in enumerate(records):
        fifo = directory / f"trace-{index}.fifo"
        os.mkfifo(fifo, 0o600)
        inputs.append((fifo, Path(entry["observations"]), int(entry["random"])))
    listing = directory / "coverage-inputs.txt"
    listing.write_text("".join(f"{kind} {fifo}\n" for fifo, _, kind in inputs))
    report = directory / "component-coverage.jsonl"
    with subprocess.Popen([binary, f"+profile={profile}", f"+list={listing}",
                           f"+report={report}"]) as reader:
        try:
            for fifo, trace, _ in inputs:
                stream(reader, fifo, trace)
        except (OSError, ValueError) as error:
            reader.terminate()
            print(f"Coverage transport failed: {error}", file=sys.stderr)
            return 1
        finally:
            for fifo, _, _ in inputs:
                fifo.unlink(missing_ok=True)
        return reader.wait()


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
