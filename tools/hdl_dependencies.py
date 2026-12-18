"""Resolve literal HDL includes against committed or on-disk build inputs."""
from hashlib import sha256
from pathlib import PurePosixPath
import re
import subprocess

from formal_symbols import uncomment


def git_bytes(root, *args):
    return subprocess.check_output(['git', *args], cwd=root, timeout=60)


def relative_path(name):
    path = PurePosixPath(name)
    if path.is_absolute() or not path.parts or '..' in path.parts or str(path) != name:
        raise ValueError(f'Invalid build input path: {name}')
    return path


class GitInputs:
    def __init__(self, root, revision):
        self.root = root
        self.entries = {}
        self.blobs = {}
        for row in git_bytes(root, 'ls-tree', '-r', '-z', revision).split(b'\0'):
            if row:
                info, name = row.split(b'\t', 1)
                mode, _, identity = info.decode().split()
                self.entries[name.decode(errors='surrogateescape')] = mode, identity

    def exists(self, name):
        return name in self.entries

    def read(self, name):
        relative_path(name)
        if name not in self.entries:
            raise ValueError(f'Missing build input: {name}')
        mode, identity = self.entries[name]
        if mode not in ('100644', '100755'):
            raise ValueError(f'Nonregular build input: {name}')
        if identity not in self.blobs:
            self.blobs[identity] = git_bytes(self.root, 'cat-file', 'blob', identity)
        return self.blobs[identity]


class WorktreeInputs:
    def __init__(self, root, committed):
        self.root = root
        self.committed = committed

    def exists(self, name):
        path = self.root
        for part in relative_path(name).parts:
            path /= part
            if path.is_symlink():
                raise ValueError(f'Symlink in build input lookup: {path.relative_to(self.root)}')
        return self.committed.exists(name) or path.exists()

    def read(self, name):
        if not self.exists(name):
            raise ValueError(f'Missing build input: {name}')
        path = self.root / name
        if not path.is_file():
            raise ValueError(f'Missing or nonregular worktree input: {name}')
        contents = path.read_bytes()
        if contents != self.committed.read(name):
            raise ValueError(f'Worktree build input differs byte for byte: {name}')
        return contents


def include_paths(inputs, source, dirs, registered, external, uvm):
    text = uncomment(inputs.read(source).decode())
    for match in re.finditer(r'"(?:\\.|[^"\\])*"|\x60include\b([^\n]*)', text):
        if match[1] is None:
            continue
        literal = re.fullmatch(r'\s*"([^"\n]+)"\s*', match[1])
        if not literal:
            raise ValueError(f'Nonliteral or ambiguous include in {source}')
        name = relative_path(literal[1])
        locations = ('', str(PurePosixPath(source).parent), *dirs)
        found = [path for path in dict.fromkeys(str(PurePosixPath(folder) / name) for folder in locations)
                 if inputs.exists(path)]
        if str(name) in external:
            if found:
                raise ValueError(f'Include shadowing in {source}: {name} resolves to {found}')
            yield external[str(name)]
        elif not found:
            raise ValueError(f'Missing build input for include in {source}: {name}')
        elif len(found) != 1 or (uvm and (uvm / name).exists()):
            raise ValueError(f'Ambiguous or shadowed include in {source}: {name} ({found})')
        elif found[0] not in registered:
            raise ValueError(f'Unexpected build input for include in {source}: {found[0]}')
        else:
            yield found[0]


def hdl_dependencies(inputs, sources, headers, include_dirs, *, external=None, uvm=None):
    """Require a unique registered resolution in every branch of each source.

    Search the union of the current compiler lookup locations. Reject shadowing
    even when one frontend would prefer the registered file.
    """
    external = external or {}
    registered = set(sources) | set(headers)
    for directory in include_dirs:
        relative_path(directory)
    return {
        name: {'sha256': sha256(inputs.read(name)).hexdigest(),
               'includes': list(include_paths(inputs, name, include_dirs, registered, external, uvm))}
        for name in dict.fromkeys([*sources, *headers])
    }
