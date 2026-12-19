"""Hosted impact analysis from source registrations and public production HDL."""
import json
from pathlib import PurePosixPath
import re

from hdl_dependencies import GitInputs, include_paths, relative_path

REGISTRY = 'verification/ci-suites.json'
SHARED = ('.github/', 'tools/', 'verification/', 'docs/spec/', 'docs/decisions/',
          'docs/implementation/', 'Makefile', 'AGENTS.md', 'CONTRIBUTING.md')
PROSE = ('README.md', 'docs/bugs.md', 'docs/status.md', 'docs/results/')


def matches(path, prefixes):
    return any(path == prefix or (prefix.endswith(('/', '-', '_')) and path.startswith(prefix))
               or (not PurePosixPath(prefix).suffix and path.startswith(prefix)
                   and path[len(prefix):].startswith(('_', '-', '.')))
               for prefix in prefixes)


def manifest_paths(tree, name, seen=()):
    relative_path(name)
    if '/' in name or name in seen:
        raise ValueError(f'Invalid or cyclic source set {name}')
    path = f'verification/sources/{name}.json'
    record = json.loads(tree.read(path))
    paths, headers, dirs = {path}, set(), set(record['include_dirs'])
    for key in ('sources', 'production_sources', 'verification_sources', 'formal_sources'):
        paths.update(record.get(key, []))
    for key in ('headers', 'production_headers', 'verification_headers'):
        headers.update(record.get(key, []))
    if 'extends' in record:
        inherited, more_headers, more_dirs = manifest_paths(tree, record['extends'], (*seen, name))
        paths.update(inherited)
        headers.update(more_headers)
        dirs.update(more_dirs)
    if len(paths) == 1 and not headers:
        raise ValueError(f'Empty source set {path}')
    return paths, headers, dirs


def source_dependencies(tree, name):
    files, headers, dirs = manifest_paths(tree, name)
    registered = files | headers
    for path in registered:
        relative_path(path)
        if tree.entries.get(path, (None,))[0] not in ('100644', '100755'):
            raise ValueError(f'Missing or nonregular registered input {path}')
    # Inspect public production directives. Private verification remains opaque.
    # A new lookup candidate for any registered header also invalidates the
    # analysis, even before we know which private translation unit uses it.
    lookup = {'', *dirs, *(str(PurePosixPath(path).parent) for path in registered if not path.endswith('.json'))}
    for header in headers:
        name = PurePosixPath(header).name
        for directory in lookup:
            candidate = str(PurePosixPath(directory) / name)
            if candidate != header and tree.exists(candidate):
                raise ValueError(f'Possible include shadowing of {header} by {candidate}')
    for path in registered:
        if path.startswith('rtl/'):
            list(include_paths(tree, path, sorted(dirs), registered, {}, None))
    return registered


def impact(root, revisions, changed, registry):
    """Return changed inputs per suite, or raise when scope cannot be proven."""
    if not revisions or not changed:
        raise ValueError('Complete merge-base diff unavailable')
    if REGISTRY in changed:
        raise ValueError('Campaign registration changed')
    base, head = (GitInputs(root, revision) for revision in revisions)
    baseline_registry = {name: row for name, row in json.loads(base.read(REGISTRY)).items()
                         if name != '_execution'}
    proposed_registry = {name: row for name, row in json.loads(head.read(REGISTRY)).items()
                         if name != '_execution'}
    if not registry or baseline_registry != registry or proposed_registry != registry:
        raise ValueError('Campaign registration missing or divergent')
    result = {suite: set() for suite in registry}
    for suite, record in registry.items():
        for tree in (base, head):
            dependencies = set()
            for name in record['manifests']:
                dependencies.update(source_dependencies(tree, name))
            if 'projection' in record:
                projection = json.loads(tree.read(record['projection']))
                dependencies.update(item['path'] for item in projection['files']
                                    if item['path'].startswith(('rtl/', 'docs/spec/')))
            result[suite].update(path for path in changed
                                 if path in dependencies or matches(path, record['paths']))
    owned = set().union(*result.values())
    for path in set(changed):
        if path.startswith('docs/spec/') and not any(matches(path, row['paths']) for row in registry.values()):
            raise ValueError(f'Shared normative input changed: {path}')
    for path in set(changed) - owned:
        if matches(path, SHARED):
            raise ValueError(f'Shared infrastructure or normative input changed: {path}')
        if matches(path, PROSE):
            continue
        if path.startswith('rtl/') and re.search(r'\.(?:svh?|vh?)$', path):
            modes = [tree.entries[path][0] for tree in (base, head) if path in tree.entries]
            if len(modes) == 1 and modes[0] in ('100644', '100755'):
                continue
        raise ValueError(f'Unclassified dependency impact: {path}')
    resolved = set()

    def propagate(suite):
        if suite in resolved:
            return
        record = registry[suite]
        for observed in record.get('observes', []):
            propagate(observed)
            result[suite].update(path for path in result[observed]
                                 if path.startswith(('rtl/', 'docs/spec/')))
        for component in record.get('integrates', []):
            propagate(component)
            result[suite].update(result[component])
        resolved.add(suite)

    for suite in registry:
        propagate(suite)
    return {name: sorted(paths) for name, paths in result.items()}
