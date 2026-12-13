"""Bind memory/TX evidence to the registered production merge."""
import argparse
from functools import lru_cache
from hashlib import sha256
import json
import re
import subprocess

from evidence import ROOT
from registry import sources


MERGED_SOURCE_REGISTRY = 'verification/multi-egress-memory-tx/merged-source.json'
REVISION_FIELDS = ('original_base', 'qualified_candidate_revision', 'merged_production_revision')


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
            'candidate_tree': tree, 'production_tree': git_text('rev-parse', f'{merged}:rtl', root=root)}


def verify_merged_checkout(revision, record=None, root=ROOT):
    if record is None:
        record = registered_merge(root)
    evidence = verify_merge(record, root)
    merged = evidence['merged_production_revision']
    git_bytes('merge-base', '--is-ancestor', merged, revision, root=root)
    if git_text('rev-parse', f'{revision}:rtl', root=root) != evidence['production_tree']:
        raise ValueError('Checkout production tree differs from the registered merge')
    return evidence


@lru_cache(maxsize=None)
def input_digest(revision, path):
    return sha256(git_bytes('show', f'{revision}:{path}')).hexdigest()


def coverage_build_inputs():
    registry = sources('multi-egress-memory-tx-candidate')
    return registry['sources'] + registry['headers']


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
    inputs = coverage_build_inputs()
    expected = {name: input_digest(merged, name) for name in inputs if name.startswith('rtl/')}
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--checkout', default='HEAD')
    parser.add_argument('--main', required=True)
    args = parser.parse_args()
    record = registered_merge()
    evidence = verify_merged_checkout(args.checkout, record)
    verify_merged_checkout(args.main, record)
    print(json.dumps(evidence))


if __name__ == '__main__':
    main()
