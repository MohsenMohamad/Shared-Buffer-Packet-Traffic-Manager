#!/usr/bin/env python3
"""Enforce the Tier 0 contract between registered campaigns and executable CI."""
import argparse
import ast
import json
import os
from pathlib import Path
import re
import shlex
import subprocess

import yaml

from ci_dependencies import manifest_paths
from ci_registration import campaigns, entries, parse, read_registry, unique_mapping, unique_owners


class WorkflowLoader(yaml.SafeLoader):
    pass


def workflow_mapping(loader, node):
    loader.flatten_mapping(node)
    return unique_mapping(loader.construct_pairs(node, deep=True))


WorkflowLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, workflow_mapping)


class Files:
    def __init__(self, root):
        self.root = root

    def read(self, path):
        return (self.root / path).read_bytes()


def verify_dependencies(root, suites, execution):
    files = Files(root)
    for name, row in suites.items():
        for path in row['paths']:
            # Bare prefixes and directory scopes can match future block paths.
            # A concrete filename is a dependency reference.
            if Path(path).suffix and not (root / path).is_file():
                raise ValueError(f'Stale dependency {name}: {path}')
        for manifest in row['manifests']:
            sources, headers, directories = manifest_paths(files, manifest)
            for path in entries({'paths': sorted(sources | headers)}, 'paths', paths=True):
                if not (root / path).is_file():
                    raise ValueError(f'Missing registered source {name}: {path}')
            for path in entries({'paths': sorted(directories)}, 'paths', paths=True):
                if not (root / path).is_dir():
                    raise ValueError(f'Missing include directory {name}: {path}')
        if 'projection' in row:
            projection = parse(files.read(row['projection']))
            for path in entries({'paths': [item['path'] for item in projection['files']]}, 'paths', paths=True):
                if not (root / path).is_file():
                    raise ValueError(f'Missing projection input {name}: {path}')
    for path in execution.get('migrations', {}).values():
        if not (root / path).is_file():
            raise ValueError(f'Missing migration decision {path}')


def verify_targets(root, owners):
    # Public rules are static Make targets. Internal helpers use an underscore
    # prefix. This inventories declarations without running make or a recipe.
    rules = set()
    lines = (root / 'Makefile').read_text().replace('\\\n', ' ').splitlines()
    for index, line in enumerate(lines):
        match = re.match(r'^([\w.% -]+):(?!=)', line)
        if not match or line.startswith(('.', ' ')):
            continue
        for target in match[1].split():
            if target.startswith('_'):
                continue
            if '%' in target or target in rules:
                raise ValueError(f'Ambiguous public Make target {target}')
            if not lines[index + 1:index + 2] or not lines[index + 1].startswith('\t'):
                raise ValueError(f'Public target {target} has no recipe')
            rules.add(target)
    compare('public Make targets', set(owners['target']), rules)


def compare(label, registered, actual):
    missing, stale = actual - registered, registered - actual
    if missing or stale:
        raise ValueError(f'{label}: unregistered {sorted(missing)}, stale {sorted(stale)}')


def runner_capabilities(root):
    """Read the command dispatch keys without importing or executing the runner."""
    main = ast.parse((root / 'tools/run.py').read_text())
    result = set()
    for item in ast.walk(main):
        if isinstance(item, ast.Assign):
            for target in item.targets:
                if isinstance(target, ast.Name) and target.id == 'gates' and isinstance(item.value, ast.Call):
                    for entry in item.value.keywords:
                        if entry.arg:
                            result.add(entry.arg)
                        elif isinstance(entry.value, ast.Dict):
                            result.update(ast.literal_eval(key) for key in entry.value.keys)
                if (isinstance(target, ast.Subscript) and isinstance(target.value, ast.Name)
                        and target.value.id == 'gates' and isinstance(target.slice, ast.Constant)):
                    result.add(target.slice.value)
    return result


def verify_executor(root, job, owners, execution):
    cases = {}
    for step in job['steps']:
        identity = step.get('id', '')
        if not identity.startswith('campaign-'):
            continue
        condition = step.get('if', '')
        one = re.fullmatch(r"\$\{\{ inputs\.gate == '([a-z0-9-]+)' \}\}", condition)
        group = re.fullmatch(
            r"\$\{\{ (?:!cancelled\(\) && steps\.validation\.outcome == 'success' && )?"
            r"contains\(fromJSON\('([^']+)'\), inputs\.gate\) \}\}", condition)
        if not (one or group) or not (step.get('run') or step.get('uses')) or step.get('continue-on-error'):
            raise ValueError(f'No required executable selector for {identity}')
        gates = [one[1]] if one else entries({'gates': json.loads(group[1])}, 'gates')
        for gate in gates:
            if gate in cases:
                raise ValueError(f'Ambiguous executor gate {gate}')
            cases[gate] = identity
    compare('reusable hardware gates', set(owners['gate']), set(cases))
    compare('tool capability dispatch', set(execution['capability']),
            {name for name, step in cases.items() if step == 'campaign-capability'})
    unknown = set(execution['capability']) - runner_capabilities(root)
    if unknown:
        raise ValueError(f'Capability missing from runner dispatch: {sorted(unknown)}')
    for step in job['steps']:
        literals = re.findall(r"inputs\.gate == '([a-z0-9-]+)'", step.get('if', ''))
        if set(literals) - cases.keys():
            raise ValueError(f'Unregistered hardware step gates: {sorted(set(literals) - cases.keys())}')


def verify_matrix(workflow, job, body, record, all_jobs):
    strategy = body.get('strategy', {})
    matrix = strategy.get('matrix')
    if matrix != record.get('matrix'):
        raise ValueError(f'{workflow}:{job} has an unregistered or stale matrix')
    for value in (matrix or {}).values():
        if isinstance(value, list):
            identities = [json.dumps(v, sort_keys=True) for v in value]
            if not identities or len(identities) != len(set(identities)):
                raise ValueError(f'Empty or duplicate matrix entries in {workflow}:{job}')
        elif isinstance(value, str):
            references = re.findall(r'needs\.([\w-]+)\.outputs\.([\w-]+)', value)
            if not references:
                raise ValueError(f'Matrix for {workflow}:{job} must reference a registered producer')
            for producer, output in references:
                if producer not in body.get('needs', []) or output not in all_jobs.get(producer, {}).get('outputs', {}):
                    raise ValueError(f'Invalid matrix producer {producer}.{output} for {workflow}:{job}')
                declared = all_jobs[producer]['outputs'][output]
                step = re.fullmatch(r'\$\{\{ steps\.([\w-]+)\.outputs\.[\w-]+ \}\}', declared)
                if not step or not any(entry.get('id') == step[1] and entry.get('run')
                                       for entry in all_jobs[producer].get('steps', [])):
                    raise ValueError(f'Missing matrix producer step for {producer}.{output}')
        else:
            raise ValueError(f'Invalid matrix for {workflow}:{job}')


def verify_gate_matrix(jobs, job, output, label):
    body = jobs.get(job, {})
    reference = 'needs.policy.outputs.' + output
    condition = f"${{{{ {reference} != '' && {reference} != '[]' }}}}"
    if (body.get('if') != condition or body.get('name') != label + '-${{ matrix.gate }}'
            or body.get('uses') != './.github/workflows/hardware-job.yml'
            or body.get('strategy', {}).get('matrix') != {'gate': f'${{{{ fromJSON({reference}) }}}}'}
            or not {'policy', 'prepare'} <= set(body.get('needs', []))):
        raise ValueError(f'{job} must execute its required policy-selected matrix')


def uses_campaign_target(steps, targets):
    for step in steps:
        for line in step.get('run', '').splitlines():
            if re.match(r'^\s*(?:\./)?make\s', line):
                arguments = shlex.split(line, comments=True)
                if targets.intersection(arguments[1:]):
                    return True
    return False


def verify_workflows(root, suites, execution, owners):
    directory = root / '.github/workflows'
    actual = {p.name: yaml.load(p.read_text(), Loader=WorkflowLoader)
              for p in directory.iterdir() if p.suffix in ('.yml', '.yaml')}
    registered = execution['workflows']
    compare('workflows', set(registered), set(actual))
    dedicated = {row['campaign'] for rows in registered.values() for row in rows.values()
                 if row['class'] == 'dedicated'}
    if {name for name, row in suites.items() if row['class'] == 'dedicated'} - dedicated:
        raise ValueError('Dedicated campaign is missing its workflow implementation')
    ordinary = owners['job'].keys() - {'memory-tx-qualification'}
    targets = {target for target, owner in owners['target'].items() if owner != '_execution'}
    for filename, workflow in actual.items():
        jobs = workflow['jobs']
        rows = dict(registered[filename])
        if filename == 'toolchain.yml':
            for name in ordinary:
                if name in rows:
                    raise ValueError(f'Duplicate hosted job registration {name}')
                rows[name] = {'class': 'hosted', 'campaign': owners['job'][name]}
            if not ordinary <= set(jobs.get('full-ci-summary', {}).get('needs', [])):
                raise ValueError('A registered hosted job is missing from full-ci-summary')
        compare(f'{filename} jobs', set(rows), set(jobs))
        for name, body in jobs.items():
            row = rows[name]
            if not (body.get('steps') or body.get('uses')):
                raise ValueError(f'Missing implementation for {filename}:{name}')
            if row['class'] in ('hosted', 'dedicated', 'executor') and body.get('continue-on-error'):
                raise ValueError(f'Optional execution is invalid for {filename}:{name}')
            if row['class'] == 'hosted' and (filename != 'toolchain.yml' or row['campaign'] != owners['job'].get(name)):
                raise ValueError(f'{filename}:{name} lacks a matching hosted campaign selection')
            if row['class'] == 'administration' and (body.get('strategy') or 'prepare' in body.get('needs', [])
                    or uses_campaign_target(body.get('steps', []), targets)
                    or any(step.get('uses') == './.github/actions/native-prerequisites'
                           or re.search(r'actions/download-artifact@', step.get('uses', ''))
                           and 'toolchain' in str(step.get('with', {})) for step in body.get('steps', []))):
                raise ValueError(f'Administrative job {filename}:{name} uses hardware execution infrastructure')
            verify_matrix(filename, name, body, row, jobs)
            if filename == 'toolchain.yml' and name in ordinary:
                expected = "${{ contains(fromJSON(needs.policy.outputs.jobs || '[]'), '" + name + "') }}"
                if (body.get('if') != expected or not {'policy', 'prepare'} <= set(body.get('needs', []))
                        or body.get('name', name) != name or body.get('strategy')):
                    raise ValueError(f'Hosted job {name} must use its required policy selection and stable name')
            if body.get('uses') == './.github/workflows/hardware-job.yml':
                if row['class'] not in ('shared', 'executor') or body.get('with', {}).get('gate') != '${{ matrix.gate }}':
                    raise ValueError(f'Unregistered hardware executor invocation {filename}:{name}')
    jobs = actual['toolchain.yml']['jobs']
    for enabled, name, output, label in (
            (any(row['gates'] or row.get('composed') for row in suites.values()),
             'block-gates', 'block_gates', 'block-gate'),
            (execution['capability'] or execution['smoke'] or any(row['smoke'] for row in suites.values()),
             'capability', 'capability', 'capability')):
        if enabled:
            verify_gate_matrix(jobs, name, output, label)
            if name not in jobs['full-ci-summary'].get('needs', []):
                raise ValueError(f'{name} is missing from full-ci-summary')
    verify_executor(root, actual['hardware-job.yml']['jobs']['run'], owners, execution)


def check(root, baseline=None):
    registry = read_registry(root, baseline)
    suites, execution = campaigns(registry), registry['_execution']
    owners = unique_owners(suites, execution)
    verify_dependencies(root, suites, execution)
    verify_targets(root, owners)
    verify_workflows(root, suites, execution, owners)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base')
    args = parser.parse_args()
    base = args.base
    if not base and os.environ.get('GITHUB_EVENT_NAME') == 'pull_request':
        base = parse(Path(os.environ['GITHUB_EVENT_PATH']).read_bytes())['pull_request']['base']['sha']
    if base and not re.fullmatch('[0-9a-f]{40}', base):
        parser.error('expected an immutable base commit SHA')
    try:
        check(Path(__file__).resolve().parents[1], base)
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError, yaml.YAMLError) as error:
        parser.exit(1, f'CI registration: FAIL ({error})\n')
    print('CI registration: PASS')


if __name__ == '__main__':
    main()
