"""Bind memory/TX evidence to the registered production merge."""
import argparse
import ast
from functools import lru_cache
from hashlib import sha256
import json
from itertools import product
from pathlib import Path
import re
import subprocess

from evidence import ROOT
from hdl_dependencies import GitInputs, WorktreeInputs, hdl_dependencies


MERGED_SOURCE_REGISTRY = 'verification/multi-egress-memory-tx/merged-source.json'
REVISION_FIELDS = ('original_base', 'qualified_candidate_revision', 'merged_production_revision')
# The integrated qualification, which registered the already-qualified RTL merge.
QUALIFICATION = '1280fdd9053042a17be99af4b781fbba963d332a'
PREPARATION = 'multi-egress-memory-tx-preparation'
SIMULATION = 'multi-egress-memory-tx-candidate'
FORMAL = 'multi-egress-memory-tx-formal'
SOURCE_SETS = (SIMULATION, FORMAL)
RUNNER = 'tools/multi_egress_memory_tx.py'
WORKFLOW = '.github/workflows/toolchain.yml'
CONFIG_FILES = (WORKFLOW, 'tools/registry.py', 'tools/evidence.py', 'tools/formal_solver.py',
                'tools/memory_tx_mutations.py', 'tools/memory_tx_native.py',
                'tools/dependencies.json', 'tools/packages.lock.json',
                'verification/multi-egress-memory-tx/suites.json')
COMPILE_DEFINITIONS = frozenset({
    'PREPARATION', 'CANDIDATE', 'FORMAL', 'SUITES', 'PROFILES', 'main', 'campaign', 'formal_campaign', 'store_case', 'compile_uvm',
    'code_coverage_configuration', 'qualify_uvm_plants', 'checked_toolchain',
})


def git_bytes(*argv, root=ROOT):
    return subprocess.check_output(['git', *argv], cwd=root, timeout=60)


def git_text(*argv, root=ROOT):
    return git_bytes(*argv, root=root).decode().strip()


def registered_merge(root=ROOT):
    record = json.loads((root / MERGED_SOURCE_REGISTRY).read_text())
    if any(not re.fullmatch('[0-9a-f]{40}', record[field]) for field in REVISION_FIELDS):
        raise ValueError('Expected full commit IDs in the memory/TX merged-source registration')
    return record


def verify_merge(record, root=ROOT):
    base, candidate, merged = (record[field] for field in REVISION_FIELDS)
    parents = git_text('rev-list', '--parents', '-n', '1', merged, root=root).split()
    if parents != [merged, base, candidate]:
        raise ValueError('Registered memory/TX merge parentage differs')
    tree = git_text('rev-parse', f'{merged}^{{tree}}', root=root)
    if tree != git_text('rev-parse', f'{candidate}^{{tree}}', root=root):
        raise ValueError('Registered merge tree differs from the independently qualified candidate')
    return {**{field: record[field] for field in REVISION_FIELDS},
            'candidate_tree': tree}


def manifest_path(name):
    return f'verification/sources/{name}.json'


def source_set(inputs, name):
    data = json.loads(inputs.read(manifest_path(name)))
    parent = data.get('extends')
    if parent != (PREPARATION if name == SIMULATION else None):
        raise ValueError(f'Unexpected inheritance in {name}')
    inherited = source_set(inputs, parent) if parent else {}
    result = {key: list(dict.fromkeys([*inherited.get(key, []), *data[key]]))
              for key in ('sources', 'headers', 'include_dirs')}
    return {**result, 'top': data['top']}


def workflow_configuration(contents):
    """Extract the registered invocation, independent of job selection policy."""
    _, marker, job = contents.decode().partition('\n  memory-tx-qualification:\n')
    if not marker:
        raise ValueError('Missing hosted Memory/TX recipe')
    job = re.split(r'\n  [\w-]+:\n', job, maxsplit=1)[0]
    settings = re.findall(r'^ *(?:profile|latency|boundary|CXX): (.+)$', job, re.M)
    if len(settings) != 4:
        raise ValueError('Incomplete hosted Memory/TX compile configuration')
    profiles, latencies, boundary, compiler = settings
    boundaries = [json.loads(value) for value in re.findall(r"'(\[.*?\])'", boundary)]
    recipe = re.search(r'^      - name: Qualify the isolated production tree\n'
                       r'        run: \|\n((?: {10}.*\n)+)', job, re.M)
    if len(boundaries) != 2 or recipe is None:
        raise ValueError('Incomplete hosted Memory/TX compile recipe')
    return dict(profiles=profiles, latencies=latencies, boundaries=boundaries,
                compiler=compiler, recipe=recipe[1])


def compile_configuration(inputs):
    """Fingerprint the executable compile recipes and their locked configuration."""
    definitions = {}
    for node in ast.parse(inputs.read(RUNNER)).body:
        if isinstance(node, ast.FunctionDef):
            names = [node.name]
        elif isinstance(node, ast.Assign):
            names = [target.id for target in node.targets if isinstance(target, ast.Name)]
        else:
            continue
        for name in COMPILE_DEFINITIONS.intersection(names):
            definitions[name] = ast.dump(node)
    if definitions.keys() != COMPILE_DEFINITIONS:
        raise ValueError('Incomplete Memory/TX compile configuration')
    configuration = {RUNNER: digest_json(definitions)}
    for name in CONFIG_FILES:
        contents = inputs.read(name)
        configuration[name] = (digest_json(workflow_configuration(contents)) if name == WORKFLOW
                               else sha256(contents).hexdigest())
    return configuration


def digest_json(data):
    return sha256(json.dumps(data, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def build_inputs(inputs, name, registered, uvm=None):
    external = {'uvm_macros.svh': 'locked UVM/src/uvm_macros.svh'} if name == SIMULATION else {}
    return hdl_dependencies(inputs, registered['sources'], registered['headers'],
                            registered['include_dirs'], external=external, uvm=uvm)


@lru_cache(maxsize=8)
def qualification_inputs(root=ROOT):
    inputs = GitInputs(root, QUALIFICATION)
    record = json.loads(inputs.read(MERGED_SOURCE_REGISTRY))
    registration = verify_merge(record, root)
    production = GitInputs(root, registration['merged_production_revision'])
    manifests = {name: inputs.read(manifest_path(name)) for name in (*SOURCE_SETS, PREPARATION)}
    configuration = compile_configuration(inputs)
    digests = {}
    for name in SOURCE_SETS:
        registered = source_set(inputs, name)
        graph = build_inputs(inputs, name, registered)
        digests[name] = {path: dependency for path, dependency in graph.items() if path.startswith('rtl/')}
        if not digests[name]:
            raise ValueError(f'Missing qualified production inputs in {name}')
        for path, dependency in digests[name].items():
            if sha256(production.read(path)).hexdigest() != dependency['sha256']:
                raise ValueError(f'Qualified production input differs from registered merge: {path}')
    return registration, record, manifests, configuration, digests


def dependency_snapshot(inputs, root=ROOT, *, uvm=None):
    """Read both immutable build recipes and the proposed dependency graph."""
    _, record, manifests, approved_configuration, _ = qualification_inputs(root)
    if json.loads(inputs.read(MERGED_SOURCE_REGISTRY)) != record:
        raise ValueError('Memory/TX merged-source registration differs from the qualified revision')
    for name, contents in manifests.items():
        if inputs.read(manifest_path(name)) != contents:
            raise ValueError(f'Memory/TX source manifest differs from the qualified revision: {name}')
    if compile_configuration(inputs) != approved_configuration:
        raise ValueError('Memory/TX compile configuration differs from the qualified revision')
    return {name: build_inputs(inputs, name, source_set(inputs, name), uvm if name == SIMULATION else None)
            for name in SOURCE_SETS}


def verify_dependency_snapshot(inputs, root=ROOT, *, uvm=None):
    registration, _, _, configuration, expected = qualification_inputs(root)
    snapshot = dependency_snapshot(inputs, root, uvm=uvm)
    for name, production in expected.items():
        actual = {path: value for path, value in snapshot[name].items() if path.startswith('rtl/')}
        changed = sorted(path for path in actual.keys() | production.keys()
                         if actual.get(path) != production.get(path))
        if changed:
            raise ValueError('Qualified production inputs differ: ' + ', '.join(changed))
    return {**registration, 'qualification_revision': QUALIFICATION,
            'production_inputs': {name: {path: dep['sha256'] for path, dep in graph.items()}
                                  for name, graph in expected.items()},
            'compile_configuration_sha256': digest_json(configuration)}


def verify_merged_checkout(revision, record=None, root=ROOT, *, worktree=False, uvm=None):
    qualified, approved, _, _, _ = qualification_inputs(root)
    if record is not None and record != approved:
        # Retain the parentage and tree checks even for an explicitly supplied record.
        verify_merge(record, root)
        raise ValueError('Memory/TX merge registration differs from the qualified revision')
    merged = qualified['merged_production_revision']
    git_bytes('merge-base', '--is-ancestor', merged, revision, root=root)
    committed = GitInputs(root, revision)
    inputs = WorktreeInputs(root, committed) if worktree else committed
    return verify_dependency_snapshot(inputs, root, uvm=uvm)


@lru_cache(maxsize=None)
def input_digest(revision, path):
    return sha256(git_bytes('show', f'{revision}:{path}')).hexdigest()


def coverage_command(build):
    compile_steps = [step['argv'] for step in build['steps'] if '--binary' in step['argv']]
    if len(compile_steps) != 1:
        raise ValueError('Expected one instrumented Verilator build')
    command = compile_steps[0].copy()
    config = build['artifacts']['coverage_configuration']
    command[command.index(config)] = '<recorded coverage configuration>'
    command[command.index('--Mdir') + 1] = '<build output>'
    return command


def check_production_digests(expected, archived, current):
    for label, manifest in (('archived', archived), ('current', current)):
        digests = {path: digest for path, digest in manifest['source_digests'].items()
                   if path.startswith('rtl/')}
        if digests != expected:
            raise ValueError(f'{label.capitalize()} registered production inputs differ from the verified merge')


def verified_coverage_pair(archived, current, old_catalog, new_catalog, registration):
    candidate = registration['qualified_candidate_revision']
    merged = registration['merged_production_revision']
    if (archived['candidate_revision'], current['candidate_revision']) != (candidate, merged):
        raise ValueError('Coverage comparison is outside the registered original/merge pair')
    baseline_dv = archived['dv_revision']
    if baseline_dv not in {registration[key]['dv_revision'] for key in ('pre_merge', 'frozen')}:
        raise ValueError('Archived DV revision is outside the registered coverage baselines')
    evidence = verify_merged_checkout(current['dv_revision'], registration)
    baseline = GitInputs(ROOT, QUALIFICATION)
    registered = source_set(baseline, SIMULATION)
    inputs = registered['sources'] + registered['headers']
    expected = evidence['production_inputs'][SIMULATION]
    check_production_digests(expected, archived, current)
    for build, catalog in ((archived, old_catalog), (current, new_catalog)):
        if (build['result'] != 'PASS' or build['dirty'] or build.get('disposable_rtl') or
                any(build[field] != catalog[field] for field in ('candidate_revision', 'dv_revision'))):
            raise ValueError('Native catalog does not identify a clean passing instrumented build')
        revision = build['dv_revision']
        if build['effective_tree'] != git_text('merge-tree', '--write-tree', revision, build['candidate_revision']):
            raise ValueError('Native build effective tree differs from its registered source combination')
        if any(build['source_digests'].get(name) != input_digest(revision, name)
               for name in inputs if not name.startswith('rtl/')):
            raise ValueError('Native build fixture inputs differ from recorded DV revision')
        if (build['coverage_configuration_sha256'] != catalog['uvm_filter'] or
                build['build_tool_identities']['verilator']['sha256'] != catalog['verilator_sha256']):
            raise ValueError('Native catalog instrumentation differs from its build manifest')
    check_coverage_compatibility(archived, current, old_catalog, new_catalog)
    return {**evidence, 'verified_production_inputs': len(expected)}


def check_coverage_compatibility(archived, current, old_catalog, new_catalog):
    fields = ('profile', 'latency', 'stage')
    configuration = tuple(current['parameters'][field] for field in fields)
    for source in (archived, old_catalog, new_catalog):
        if tuple(source['parameters'][field] for field in fields) != configuration:
            raise ValueError('Native profile, latency or stage differs')
    instrumentation = ('verilator_sha256', 'uvm_filter', 'coverage_filters')
    if (any(old_catalog[field] != new_catalog[field] for field in instrumentation) or
            archived['locked_uvm_digests'] != current['locked_uvm_digests'] or
            coverage_command(archived) != coverage_command(current)):
        raise ValueError('Native instrumentation or locked UVM inputs differ')
    for tool in ('verilator', 'verilator_bin', 'verilator_coverage'):
        if archived['build_tool_identities'][tool]['sha256'] != current['build_tool_identities'][tool]['sha256']:
            raise ValueError(f'Native {tool} identity differs')
    if old_catalog['points'].keys() != new_catalog['points'].keys():
        raise ValueError('Native point universe differs')


def check_matrix_artifacts(directory, evidence):
    expected = {f'verified-merge-{profile}-l{latency}-{boundary}.json'
                for profile, latency, boundary in product(('small', 'primary'), (1, 2),
                                                          ('A', 'B', 'C', 'formal', 'partitions', 'mutations'))}
    actual = {}
    for path in directory.rglob('verified-merge-*.json'):
        if path.name in actual:
            raise ValueError(f'Duplicate Memory/TX production identity: {path.name}')
        actual[path.name] = json.loads(path.read_text())
    if actual.keys() != expected:
        raise ValueError(f'Unexpected or missing Memory/TX identities: {sorted(actual.keys() ^ expected)}')
    for name, archived in actual.items():
        if archived != evidence:
            raise ValueError(f'Archived Memory/TX production identity differs: {name}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--checkout', default='HEAD')
    parser.add_argument('--main', required=True)
    parser.add_argument('--matrix-artifacts', type=Path)
    args = parser.parse_args()
    record = registered_merge()
    evidence = verify_merged_checkout(args.checkout, record, worktree=True)
    verify_merged_checkout(args.main, record)
    if args.matrix_artifacts:
        check_matrix_artifacts(args.matrix_artifacts, evidence)
    print(json.dumps(evidence))


if __name__ == '__main__':
    main()
