#!/usr/bin/env python3
"""Install the optional, checksum-locked Bitwuzla executable."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import time
import zipfile

from setup_toolchain import ROOT, digest, fetch

LOCK = ROOT / 'tools/bitwuzla.lock.json'
PREFIX = ROOT / '.tools/install'
STATE = ROOT / '.tools/bitwuzla'
EXECUTABLE = PREFIX / 'bin/bitwuzla'
STAMP = STATE / 'installation.json'


def install():
    start = time.monotonic()
    pin = json.loads(LOCK.read_text())
    if f'{platform.system().lower()}-{platform.machine()}' != pin['platform']:
        raise ValueError('Bitwuzla requires Linux x86-64')
    if not all(path.is_file() for path in (ROOT / '.tools/setup.json', ROOT / '.tools/activate.sh',
                                          PREFIX / 'bin/sby', PREFIX / 'bin/yosys-smtbmc')):
        raise ValueError('Run make setup before make setup-bitwuzla')

    inputs = {str(path.relative_to(ROOT)): digest(path) for path in
              (LOCK, Path(__file__).resolve(), ROOT / 'tools/setup_toolchain.py')}
    identity = hashlib.sha256(json.dumps(inputs, sort_keys=True).encode()).hexdigest()
    downloads = ROOT / '.deps/optional/bitwuzla'
    downloads.mkdir(parents=True, exist_ok=True)
    STATE.mkdir(parents=True, exist_ok=True)
    archive = downloads / (pin['version'] + '-' + pin['asset'])
    with (STATE / '.lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        fetch(pin, archive)
        files = {'bin/bitwuzla': EXECUTABLE, 'COPYING': STATE / 'COPYING', 'AUTHORS': STATE / 'AUTHORS'}
        with zipfile.ZipFile(archive) as bundle:
            contents = {path: bundle.read(Path(pin['asset']).stem + '/' + member)
                        for member, path in files.items()}
        hashes = {str(path.relative_to(ROOT)): hashlib.sha256(data).hexdigest()
                  for path, data in contents.items()}
        recorded = json.loads(STAMP.read_text()) if STAMP.is_file() else {}
        reused = (recorded.get('identity') == identity and os.access(EXECUTABLE, os.X_OK)
                  and all((ROOT / path).is_file() and digest(ROOT / path) == checksum
                          for path, checksum in hashes.items()))
        if not reused:
            with tempfile.TemporaryDirectory(dir=STATE) as scratch:
                for path, data in contents.items():
                    staged = Path(scratch) / path.name
                    staged.write_bytes(data)
                    if path == EXECUTABLE:
                        staged.chmod(0o755)
                        check_version(staged, pin['version'])
                    staged.replace(path)
        version = check_version(EXECUTABLE, pin['version'])
        record = dict(identity=identity, inputs=inputs, release=pin, files=hashes,
                      executable=str(EXECUTABLE), version=version, reused=reused,
                      wall_seconds=round(time.monotonic() - start, 3))
        temporary = STAMP.with_suffix('.partial')
        temporary.write_text(json.dumps(record, indent=2) + '\n')
        temporary.replace(STAMP)
    print(f'Bitwuzla {version}: {"reused" if reused else "installed"} {EXECUTABLE} '
          f'({record["wall_seconds"]} s)')


def check_version(binary, expected):
    version = subprocess.check_output([binary, '--version'], text=True, timeout=30).strip()
    if version != expected:
        raise ValueError(f'Expected Bitwuzla {expected}, got {version!r}')
    return version


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--jobs', type=int, default=2, choices=range(1, 9))
    parser.parse_args()
    try:
        if not shutil.which('curl'):
            raise ValueError('Missing bootstrap prerequisite: curl')
        install()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        parser.exit(1, f'Bitwuzla setup failed: {error}\n')


if __name__ == '__main__':
    main()
