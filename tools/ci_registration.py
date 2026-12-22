"""Read campaign contracts and protect the obligations in the reviewed base."""
from pathlib import PurePosixPath
import json
import re
import subprocess

from ci_dependencies import REGISTRY

NAME = re.compile(r'[a-z][a-z0-9-]*')
SUITE_LISTS = ('manifests', 'paths', 'gates', 'jobs', 'smoke', 'targets', 'composed', 'integrates', 'observes')
SUITE_CLASSES = {'hosted', 'integration', 'dedicated'}
JOB_CLASSES = {'administration', 'toolchain', 'executor', 'hosted', 'dedicated', 'shared', 'policy'}
REQUIRED_FIELDS = {'manifests', 'paths', 'gates', 'jobs', 'smoke'}
INGRESS_DISPATCH = {
    'ingress-simulation': ('ingress-sim-',),
    'ingress-native': ('ingress-native-',),
    'ingress-performance': ('ingress-perf-', 'ingress-supplemental-'),
    'ingress-formal': ('ingress-formal-',),
    'ingress-mutations': ('ingress-mutation-', 'ingress-formal-mutation-'),
}


def unique_mapping(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError(f'Duplicate registration key {key!r}')
        result[key] = value
    return result


def parse(data):
    return json.loads(data, object_pairs_hook=unique_mapping)


def entries(record, field, *, paths=False):
    values = record.get(field, [])
    if not isinstance(values, list):
        raise ValueError(f'{field} must be a list')
    for value in values:
        if not isinstance(value, str) or not value:
            raise ValueError(f'Invalid {field} entry {value!r}')
        if paths:
            path = PurePosixPath(value.rstrip('/'))
            if path.is_absolute() or '..' in path.parts or str(path) != value.rstrip('/'):
                raise ValueError(f'Invalid registered path {value!r}')
        elif not NAME.fullmatch(value):
            raise ValueError(f'Invalid {field} identifier {value!r}')
    if len(values) != len(set(values)):
        raise ValueError(f'Duplicate entries in {field}')
    return values


def campaigns(registry):
    return {name: record for name, record in registry.items() if name != '_execution'}


def ingress_dispatch_gates(registry, group):
    """Select a group from the registered production ingress executor gates."""
    groups = {name: [] for name in INGRESS_DISPATCH}
    prefixes = sorted(((prefix, name) for name, values in INGRESS_DISPATCH.items()
                       for prefix in values), key=lambda item: len(item[0]), reverse=True)
    for gate in registry.get('ingress', {}).get('gates', []):
        for prefix, name in prefixes:
            if gate.startswith(prefix):
                groups[name].append(gate)
                break
        else:
            raise ValueError(f'No manual ingress group for registered gate {gate}')
    if not groups.get(group):
        raise ValueError(f'Empty or unknown registered ingress group {group!r}')
    return sorted(groups[group])


def unique_owners(suites, execution):
    groups = {'gate': {}, 'job': {}, 'target': {}}
    def register(group, values, owner):
        for value in values:
            if value in groups[group]:
                raise ValueError(f'Ambiguous {group} {value}: {groups[group][value]} and {owner}')
            groups[group][value] = owner
    for name, row in suites.items():
        for field in ('gates', 'smoke', 'composed'):
            register('gate', entries(row, field), name)
        register('job', entries(row, 'jobs'), name)
        register('target', entries(row, 'targets'), name)
    for field in ('capability', 'smoke'):
        register('gate', entries(execution, field), '_execution')
    register('target', entries(execution, 'local_targets'), '_execution')
    return groups


def validate(registry, *, legacy=False):
    if not isinstance(registry, dict) or not campaigns(registry):
        raise ValueError('No valid hosted campaign registration')
    suites = campaigns(registry)
    execution = registry.get('_execution')
    if not isinstance(execution, dict) and not (legacy and execution is None):
        raise ValueError('Missing execution registration')
    for name, row in suites.items():
        if not NAME.fullmatch(name) or not isinstance(row, dict):
            raise ValueError(f'Malformed campaign {name!r}')
        unknown = row.keys() - {*SUITE_LISTS, 'class', 'projection'}
        if unknown or not REQUIRED_FIELDS <= row.keys() or (
                (not legacy or 'class' in row) and row.get('class') not in SUITE_CLASSES):
            raise ValueError(f'Invalid classification or fields for {name}: {sorted(unknown)}')
        for field in SUITE_LISTS:
            entries(row, field, paths=field == 'paths')
        if 'projection' in row:
            entries({'paths': [row['projection']]}, 'paths', paths=True)
        if not any(row.get(field) for field in ('manifests', 'paths', 'projection', 'integrates', 'observes')):
            raise ValueError(f'Missing dependencies for {name}')
        if row.get('class') == 'integration' and not row.get('integrates'):
            raise ValueError(f'Integration {name} must name the campaigns it integrates')
        if row.get('class') == 'dedicated' and any(row.get(k) for k in ('gates', 'jobs', 'composed', 'smoke')):
            raise ValueError(f'Dedicated campaign {name} must register its workflow route')
    def visit(name, stack):
        if name in stack:
            raise ValueError('Cyclic campaign dependency: ' + ' -> '.join((*stack, name)))
        for dependency in (*suites[name].get('integrates', []), *suites[name].get('observes', [])):
            if dependency not in suites:
                raise ValueError(f'Unknown campaign dependency {name} -> {dependency}')
            visit(dependency, (*stack, name))
    for name in suites:
        visit(name, ())
    if execution is not None:
        if set(execution) - {'capability', 'smoke', 'local_targets', 'workflows', 'migrations'}:
            raise ValueError('Unknown execution registration fields')
        workflows = execution.get('workflows')
        if not isinstance(workflows, dict) or not workflows:
            raise ValueError('Missing workflow classification')
        for filename, rows in workflows.items():
            if not re.fullmatch(r'[\w-]+\.ya?ml', filename) or not isinstance(rows, dict):
                raise ValueError(f'Invalid workflow registration {filename!r}')
            for job, row in rows.items():
                if (not NAME.fullmatch(job) or not isinstance(row, dict) or row.get('class') not in JOB_CLASSES
                        or row.keys() - {'class', 'campaign', 'matrix'}):
                    raise ValueError(f'Invalid execution registration {filename}:{job}')
                if (row['class'] in ('hosted', 'dedicated') or 'campaign' in row) and row.get('campaign') not in suites:
                    raise ValueError(f'Unknown owning campaign for {filename}:{job}')
                if 'matrix' in row and (not isinstance(row['matrix'], dict) or not row['matrix']):
                    raise ValueError(f'Malformed matrix registration for {filename}:{job}')
        migrations = execution.get('migrations', {})
        if not isinstance(migrations, dict):
            raise ValueError('Malformed registration migrations')
        for obligation, decision in migrations.items():
            if not obligation or not isinstance(decision, str) or not decision.startswith('docs/decisions/'):
                raise ValueError('Registration migrations require a decision record')
            entries({'paths': [decision]}, 'paths', paths=True)
    unique_owners(suites, execution or {})
    return registry


def obligations(registry):
    """Stable keys for executable, classification and dependency obligations."""
    suites = campaigns(registry)
    execution = registry.get('_execution', {})
    obligations = set()
    for name, row in suites.items():
        fields = SUITE_LISTS if execution else ('gates', 'jobs', 'smoke', 'integrates', 'observes', 'manifests')
        for field in fields:
            obligations.update(f'{name}/{field}/{value}' for value in row.get(field, []))
        for field in ('class', 'projection'):
            if field in row:
                obligations.add(f'{name}/{field}/{row[field]}')
    for field in ('capability', 'smoke', 'local_targets'):
        obligations.update(f'_execution/{field}/{value}' for value in execution.get(field, []))
    for workflow, rows in execution.get('workflows', {}).items():
        for job, row in rows.items():
            if row['class'] == 'administration':
                continue
            for field in ('class', 'campaign'):
                if field in row:
                    obligations.add(f'{workflow}/{job}/{field}/{row[field]}')
            for axis, values in row.get('matrix', {}).items():
                for value in values if isinstance(values, list) else [values]:
                    identity = json.dumps(value, separators=(',', ':'), sort_keys=True)
                    obligations.add(f'{workflow}/{job}/matrix/{axis}/{identity}')
    return obligations


def base_registry(root, revision):
    listing = subprocess.check_output(['git', 'ls-tree', revision, '--', REGISTRY], cwd=root, timeout=30)
    if not listing:
        return None
    contents = subprocess.check_output(['git', 'show', f'{revision}:{REGISTRY}'], cwd=root, timeout=30)
    return validate(parse(contents), legacy=True)


def read_registry(root, revision=None):
    proposed = validate(parse((root / REGISTRY).read_text()))
    baseline = base_registry(root, revision) if revision else None
    if baseline:
        removed = obligations(baseline) - obligations(proposed)
        approved = baseline.get('_execution', {}).get('migrations', {})
        for obligation in sorted(removed):
            decision = approved.get(obligation)
            if not decision or not subprocess.check_output(
                    ['git', 'ls-tree', revision, '--', decision], cwd=root, timeout=30):
                raise ValueError(f'Cannot remove registered obligation {obligation}. '
                                 'A reviewed migration must already be present on the base.')
    return proposed
