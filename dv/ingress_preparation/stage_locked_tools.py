"""Stage the validated native installation under the isolated projection."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys
import zipfile

from setup_toolchain import BITWUZLA_FILES, archive_name, recipe_digest

root = Path.cwd().resolve()
source = Path(sys.argv[1]).resolve()
deps = json.loads((root / 'tools/dependencies.json').read_text())
packages = json.loads((root / 'tools/packages.lock.json').read_text())['packages']

def source_file(path):
    path = source / path
    if path.resolve() != path or not path.is_file():
        raise RuntimeError(f'unexpected tool input: {path}')
    return path

def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()

def copy_exact(relative, expected=None):
    original = source_file(relative)
    if expected is not None and digest(original) != expected:
        raise RuntimeError(f'locked checksum mismatch: {relative}')
    destination = root / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(original, destination)

stamp_path = '.tools/setup.json'
stamp = json.loads(source_file(stamp_path).read_text())
if stamp['sources'] != deps or stamp['packages'] != packages or stamp['recipe_sha256'] != recipe_digest():
    raise RuntimeError('Installed stamp differs from projected locks and recipe')
copy_exact(stamp_path)
for name, pin in deps.items():
    if isinstance(pin, dict) and 'url' in pin:
        copy_exact('.deps/downloads/' + archive_name(name, pin), pin['sha256'])
copy_exact('.deps/liberty.lib', deps['liberty']['sha256'])
if not stamp['uvm_digests']:
    raise RuntimeError('Missing UVM stamp')
for name, expected in stamp['uvm_digests'].items():
    p = Path(name)
    if not p.is_relative_to('.deps/src/uvm/src') or '..' in p.parts:
        raise RuntimeError(f'Unexpected UVM stamp path: {p}')
    copy_exact(p, expected)

# This compiler-development link is unused by doctor or the simulator.
# A preexisting distribution sysroot may contain this unused development
# symlink without the shared target. No simulator or doctor probe uses it.
development_link = source / '.tools/sysroot/usr/lib/x86_64-linux-gnu/libfl.so'
excluded = development_link if development_link.is_symlink() and not development_link.exists() else None

def ignore_unused_link(directory, names):
    return {excluded.name} if excluded and Path(directory) == excluded.parent else set()

runtime_dirs = [source / '.tools/install', source / '.tools/sysroot']
for directory in runtime_dirs:
    if directory.resolve() != directory:
        raise RuntimeError(f'unexpected installation symlink: {directory}')
    for name in directory.rglob('*'):
        if name.is_symlink() and name != excluded:
            resolved = name.resolve(strict=True)
            if not any(resolved.is_relative_to(allowed) for allowed in runtime_dirs):
                raise RuntimeError(f'unexpected runtime link: {name} -> {resolved}')
    shutil.copytree(directory, root / directory.relative_to(source), symlinks=True, dirs_exist_ok=True, ignore=ignore_unused_link)

for directory in runtime_dirs:
    staged = root / directory.relative_to(source)
    for name in staged.rglob('*'):
        if name.is_symlink():
            target = name.readlink()
            if target.is_absolute():
                replacement = root / target.relative_to(source)
                name.unlink()
                name.symlink_to(replacement)
            resolved = name.resolve(strict=True)
            if not any(resolved.is_relative_to(root / allowed.relative_to(source))
                       for allowed in runtime_dirs):
                raise RuntimeError(f'escaped projected tool: {name} -> {resolved}')

pin = deps['bitwuzla']
with zipfile.ZipFile(root / '.deps/downloads' / archive_name('bitwuzla', pin)) as archive:
    for member, installed in BITWUZLA_FILES.items():
        expected = hashlib.sha256(archive.read(pin['archive_root'] + '/' + member)).hexdigest()
        if digest(root / '.tools/install' / installed) != expected:
            raise RuntimeError(f'Bitwuzla installation differs: {installed}')

print(f'Validated staged archives, runtime links, Liberty, and {len(stamp["uvm_digests"])} UVM files')
