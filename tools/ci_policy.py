#!/usr/bin/env python3
"""Select hosted suites from event metadata and the complete PR merge-base diff."""
import json
import os
from pathlib import Path
import re
import subprocess
import time
from urllib.error import HTTPError, URLError

from ci_dependencies import REGISTRY, impact
from ci_registration import INGRESS_DISPATCH, campaigns, ingress_dispatch_gates, read_registry
from cleanup_toolchain_artifact import api_request

# Only orientation/prose documents are cosmetic. Never allow all docs or *.md.
COSMETIC = frozenset(('README.md',))
LABELS = {'smoke-ci': 1, 'affected-ci': 2, 'full-ci': 3}
MEMORY_TX = 'memory-tx-qualification'
FINAL_GATE = 'memory-tx-final-gate'
NATIVE_REVIEW = 'memory-tx-native-review'
DEDICATED_BRANCH = 'dv/multi-egress-memory-tx-qualification'
INGRESS_SPLIT_GATES = ('ingress-sim-ram-primary-2', 'ingress-sim-store-primary-1')
INGRESS_PARTS = ('first', 'second')
INGRESS_MUTATION_SELECTIONS = {
    'closeout': ('ingress-mutation-wrong-reservation-count', 'ingress-mutation-missing-cleanup-grant',
                 'ingress-formal-mutation-descriptor-count'),
    'grants': ('ingress-mutation-wrong-grant-destination', 'ingress-mutation-rejection-consumes-rank',
                'ingress-formal-mutation-descriptor-count'),
    'write': ('ingress-mutation-wrong-write-cursor', 'ingress-mutation-early-publication'),
    'receive': ('ingress-mutation-same-edge-capture-service', 'ingress-mutation-wrong-rejection-priority',
                'ingress-mutation-partial-cell-byte-order'),
    'lifetime': ('ingress-mutation-broken-disposition-wrap', 'ingress-mutation-premature-cleanup-descriptor-release',
                 'ingress-mutation-premature-cleanup-credit-release'),
    'tx-due': ('ingress-formal-mutation-tx-due-slot',),
    'tx-output': ('ingress-formal-mutation-tx-held-final', 'ingress-formal-mutation-tx-presentation'),
    'tx-held-final': ('ingress-formal-mutation-tx-held-final',),
    'queue-singleton': ('ingress-formal-mutation-queue-singleton',),
    'cleanup-deadline': ('ingress-formal-mutation-cleanup-deadline',),
    'descriptor-reuse': ('ingress-mutation-admission-reuses-cleanup-descriptor',),
    'descriptor-release': ('ingress-formal-mutation-descriptor-release',),
    'full-stage-discard': ('ingress-formal-mutation-full-stage-discard',),
    'full-capture': ('ingress-mutation-accept-while-capture-full-and-blocked',),
    'shutdown': ('ingress-mutation-idle-with-live-pool-ownership',),
    'arithmetic': ('ingress-mutation-ignore-protected-minimum', 'ingress-mutation-round-alpha-up'),
    'abort-owners': ('ingress-mutation-wrong-reused-status-tag', 'ingress-mutation-invalidate-older-final-on-younger-abort',
                     'ingress-mutation-drop-mark-edge-write-from-cleanup',
                     'ingress-mutation-admission-reuses-cleanup-credit'),
    'reset-ecn': ('ingress-mutation-staged-word-survives-reset', 'ingress-mutation-ecn-uses-post-reservation-credit'),
}
INGRESS_FORMAL_FOCUS = {'tx-configured': 'tx', 'tx-witness': 'tx', 'physical-mark': 'cleanupmark',
                       'physical-head': 'cleanupmark', 'physical-prefix-witness': 'cleanupmark',
                       'physical-link-memory': 'cleanupmark', 'physical-empty-mark-witness': 'cleanupmark',
                       'write-choice': 'control', 'tx-output-safety': 'tx', 'stage-position-range': 'control',
                       'receive-suffix': 'control', 'small-status-pressure': 'control', 'tx-frame-ownership': 'tx',
                       'tx-slot-lifetime': 'tx', 'publication-shape': 'control',
                       'prefix-fixed': 'prefix', 'prefix-dynamic': 'prefix', 'cell-pool-population': 'allocate',
                       'ingress-descriptor-handoff': 'descriptor', 'admission-masks': 'prefix',
                       'tx-read-owner-handoff': 'tx', 'stage-service': 'control', 'reserved-credit': 'credit',
                       'reserved-projection': 'credit', 'admission-supply': 'prefix',
                       'admission-comparator': 'prefix', 'tx-premises': 'tx',
                       'descriptor-population-primary': 'allocate', 'descriptor-events': 'descriptor',
                       'rx-descriptor-ownership': 'descriptor', 'descriptor-ownership-small': 'descriptor',
                       'resource-handoffs': 'credit', 'resource-ownership': 'credit', 'resource-walks': 'cleanup',
                       'capture-phase': 'control', 'small-final-stage-service': 'control',
                       'small-status-bound': 'control', 'resource-lifetime-witnesses': 'tx',
                       'admission-table-projection': 'prefix', 'paired-cell-generations': 'allocate',
                       'protected-queue-spend': 'prefix', 'queue-metadata-generation': 'descriptor',
                       'empty-dynamic-floor': 'prefix', 'descriptor-retirement-ordinal': 'descriptor',
                       'written-publication-history': 'control', 'published-frame-lifetime': 'descriptor',
                       'live-admission-arithmetic': 'prefix', 'primary-queue-order': 'descriptor',
                       'primary-descriptor-ownership': 'descriptor', 'small-physical-ownership': 'allocate',
                       'primary-frame-frontiers': 'descriptor', 'small-stage-residues': 'control',
                       'primary-physical-return': 'allocate', 'primary-consumer-assignments': 'tx',
                       'primary-paired-assignments': 'allocate', 'primary-assignment-extent': 'allocate',
                       'primary-stage-residues': 'control', 'cleanup-mark-ownership': 'cleanupmark',
                       'staging-preservation': 'control', 'cleanup-terminal-recovery': 'cleanup',
                       'tx-payload-preservation': 'tx'}


def pr_revisions(event, root):
    pr = event['pull_request']
    base, head = pr['base']['sha'], pr['head']['sha']
    if not all(re.fullmatch(r'[0-9a-f]{40}', sha) for sha in (base, head)):
        raise ValueError('Missing immutable PR base/head SHA')
    ancestors = subprocess.check_output(['git', 'merge-base', '--all', base, head],
                                        cwd=root, timeout=60).decode().split()
    if len(ancestors) != 1:
        raise ValueError('Missing or ambiguous PR merge base')
    return ancestors[0], head


def paths_between(root, base, head, include_deletions=True):
    options = [] if include_deletions else ['--diff-filter=ACMRT']
    data = subprocess.check_output(
        ['git', 'diff', '--name-only', '--no-renames', '-z', *options, base, head],
        cwd=root, timeout=60)
    if not data and not include_deletions:
        return []
    if not data.endswith(b'\0'):
        raise ValueError('Empty or incomplete PR diff')
    return data[:-1].decode('utf-8').split('\0')


def complete_paths(event, root, *, include_deletions=True):
    """Local Git has no API pagination cap; any missing history fails closed."""
    base, head = pr_revisions(event, root)
    return paths_between(root, base, head, include_deletions)


def request(name, event, paths):
    """Return the requested tier, specialized route and reason."""
    if name == 'push':
        return 3, 'normal', 'main push'
    if name == 'workflow_dispatch':
        inputs = event.get('inputs', {})
        final = inputs.get('memory_tx_final_qualification') in (True, 'true')
        baseline, archive = (inputs.get(f'memory_tx_native_{field}') for field in ('baseline', 'source'))
        choice = inputs.get('ci_tier', 'complete')
        archive_run = inputs.get('ingress_observation_run', '')
        split_only = inputs.get('ingress_split_only') in (True, 'true')
        native_configuration = inputs.get('ingress_native_configuration_only') in (True, 'true')
        if archive_run:
            patterns = {'ingress-simulation': r'(?:[1-9][0-9]*(?::[1-9][0-9]*){0,6}|small-structural-[1-9][0-9]*(?::[1-9][0-9]*){5}|directed|composition|format-reset|format-turnover|component-composition|status-double-completion|abort-cell-reuse|reset-transport-reuse|reset-pending-grant|disposition-order|standalone-lifetime|admission-boundaries(?:-composed)?|staging-geometry|zero-unreserved-write)',
                        'ingress-native': r'(?:[1-9][0-9]*(?::[1-9][0-9]*){1,8}|credit-pressure(?:-primary)?|directed-witnesses|threshold-pressure|stage-pressure|reserved-boundary|control-directions)',
                        'ingress-performance': r'shaping',
                        'ingress-formal': rf'(?:{"|".join(INGRESS_FORMAL_FOCUS)})',
                        'ingress-mutations': r'(?:closeout|grants|write|receive|lifetime|tx-due|reset-ecn|shutdown|arithmetic|tx-output|abort-owners|queue-singleton|full-capture|tx-held-final|cleanup-deadline|descriptor-reuse|descriptor-release|full-stage-discard)'}
            if (choice not in patterns or split_only or native_configuration or not isinstance(archive_run, str)
                    or not re.fullmatch(patterns[choice], archive_run)):
                raise ValueError('Invalid observation, archive or closeout selection for the ingress route')
            archive_ids = archive_run.removeprefix('small-structural-').split(':')
            if len(set(archive_ids)) != len(archive_ids):
                raise ValueError('Use distinct ingress baseline and extension archives')
        if split_only and choice != 'ingress-simulation':
            raise ValueError('Partition selection requires the ingress simulation route')
        if native_configuration and choice != 'ingress-native':
            raise ValueError('Configuration-only selection requires the ingress native route')
        if choice in INGRESS_DISPATCH:
            if (any((final, baseline, archive, inputs.get('pool_candidate_revision'),
                     inputs.get('queue_candidate_revision')))
                    or inputs.get('scheduler_safety') not in (None, '', 'partitioned')
                    or inputs.get('memory_tx_final_qualification') not in (None, '', False, 'false')):
                raise ValueError('A partial ingress campaign cannot request another qualification route')
            return 2, choice, 'Manual partial ingress campaign'
        if choice not in ('smoke', 'affected', 'complete'):
            raise ValueError(f'Empty or unknown CI selection {choice!r}')
        if archive and (not baseline or final):
            raise ValueError('Historical archive review requires a baseline and a separate dispatch')
        if archive:
            return 0, 'archive', 'historical native evidence replay'
        if baseline:
            return 3 if final else 2, 'final' if final else 'coverage', 'registered Memory/TX dispatch'
        if final or inputs.get('pool_candidate_revision') or inputs.get('queue_candidate_revision'):
            return 3, 'normal-final' if final else 'normal', 'explicit candidate qualification'
        return {'smoke': 1, 'affected': 2, 'complete': 3}[choice], 'normal', 'manual tier request'
    if name != 'pull_request':
        raise ValueError('Unsupported CI event: ' + name)
    action = event.get('action')
    if action == 'labeled' and event.get('label', {}).get('name') not in LABELS:
        return 0, 'normal', 'unrelated label event'
    pr = event.get('pull_request')
    if (action not in ('opened', 'synchronize', 'reopened', 'ready_for_review', 'labeled')
            or not isinstance(pr, dict) or not isinstance(pr.get('draft'), bool)):
        return 3, 'normal', 'incomplete pull request metadata'
    try:
        labels = [item['name'] for item in pr.get('labels', [])]
        if action == 'labeled':
            labels.append(event['label']['name'])
        if not all(isinstance(label, str) for label in labels):
            raise TypeError('Label names must be strings')
        tier = max((LABELS.get(label, 0) for label in labels), default=0)
    except (KeyError, TypeError):
        return 3, 'normal', 'malformed request labels'
    if isinstance(pr.get('head'), dict) and pr['head'].get('ref') == DEDICATED_BRANCH:
        return (3, 'normal-final' if tier == 3 else 'final', 'dedicated Memory/TX qualification')
    if tier:
        return tier, 'normal', 'highest requested label ' + next(label for label in LABELS if LABELS[label] == tier)
    if action == 'ready_for_review':
        return 2, 'normal', 'ready for review'
    if pr['draft']:
        return 0, 'normal', 'unlabeled draft iteration'
    if paths and set(paths) <= COSMETIC:
        return 0, 'normal', 'allowlisted prose-only change'
    return 2, 'normal', 'substantive ready PR'


def plan(name, event, paths, revisions, root):
    requested, route, reason = request(name, event, paths)
    base = revisions[0] if revisions else None
    if name == 'pull_request' and revisions:
        base = event['pull_request']['base']['sha']
    document = read_registry(root, base)
    registry, execution = campaigns(document), document['_execution']
    ordinary_suites = {suite for suite, row in registry.items() if row['class'] != 'dedicated'}
    normal_jobs = sorted({job for row in registry.values() for job in row['jobs']} - {MEMORY_TX})
    affected = {suite: [] for suite in registry}
    tier = requested
    if name == 'pull_request' and paths and REGISTRY in paths and requested >= 2:
        tier = 3
        route = 'normal-final' if route == 'final' else route
        reason += '. Campaign registration changed'
    if route in ('normal', 'normal-final') and tier in (1, 2):
        try:
            affected = impact(root, revisions, paths, registry)
        except (KeyError, TypeError, OSError, ValueError, SyntaxError, subprocess.SubprocessError) as error:
            reason += '. ' + str(error).partition('\n')[0]
            if requested == 2:
                tier = 3
            else:
                affected = {suite: paths or [] for suite in registry}
                # A manual smoke request without a comparison still exercises representative cases.
                if not paths:
                    affected = {suite: ['<scope unavailable>'] for suite in registry}
    ordinary = route in ('normal', 'normal-final')
    selected = {suite for suite in ordinary_suites if affected[suite]}
    if ordinary and tier == 3:
        selected = ordinary_suites
        if paths:
            for suite in selected:
                if not affected[suite]:
                    affected[suite] = paths
    cap = list(execution['capability']) if ordinary and tier >= 2 else []
    if ordinary and tier == 1:
        cap = [*execution['smoke'], *(case for suite in sorted(selected) for case in registry[suite]['smoke'])]
    blocks = sorted({gate for suite in selected for gate in registry[suite]['gates']}) if tier >= 2 else []
    partial = route in INGRESS_DISPATCH
    formal_focus = event['inputs'].get('ingress_observation_run', '') if route == 'ingress-formal' else ''
    if partial:
        blocks = ingress_dispatch_gates(registry, route)
        if route == 'ingress-mutations':
            mutation_selection = INGRESS_MUTATION_SELECTIONS.get(event['inputs'].get('ingress_observation_run'))
            if mutation_selection:
                if not set(mutation_selection) <= set(blocks):
                    raise ValueError('The selected ingress mutation gates must be registered')
                blocks = list(mutation_selection)
        if formal_focus:
            group = INGRESS_FORMAL_FOCUS[formal_focus]
            profiles = {'tx-witness': ('primary',), 'physical-prefix-witness': ('primary',),
                        'reserved-projection': ('primary',),
                        'descriptor-population-primary': ('primary',),
                        'descriptor-ownership-small': ('small',), 'descriptor-retirement-ordinal': ('small',),
                        'published-frame-lifetime': ('small',), 'primary-queue-order': ('primary',),
                        'primary-descriptor-ownership': ('primary',), 'small-physical-ownership': ('small',),
                        'primary-frame-frontiers': ('primary',), 'primary-physical-return': ('primary',),
                        'primary-consumer-assignments': ('primary',),
                        'primary-paired-assignments': ('primary',),
                        'primary-assignment-extent': ('primary',),
                        'primary-stage-residues': ('primary',),
                        'cleanup-terminal-recovery': ('primary',),
                        'physical-empty-mark-witness': ('primary',), 'small-status-pressure': ('small',),
                        'small-final-stage-service': ('small',), 'small-status-bound': ('small',),
                        'small-stage-residues': ('small',)}.get(
                formal_focus, ('primary', 'small'))
            focused_gates = [f'ingress-formal-{group}-{profile}-{latency}'
                             for profile in profiles for latency in (1, 2)]
            if not set(focused_gates) <= set(blocks):
                raise ValueError('The requested focused ingress proof gates must be registered')
            blocks = focused_gates
    native_configuration = (route == 'ingress-native' and
                            event['inputs'].get('ingress_native_configuration_only') in (True, 'true'))
    ingress_scans = []
    ingress_parts = []
    ingress_archive = ''
    directed_only = False
    native_archive = event['inputs'].get('ingress_observation_run', '') if route == 'ingress-native' else ''
    if native_archive in ('credit-pressure-primary', 'threshold-pressure'):
        blocks = [gate for gate in blocks if '-primary-' in gate]
    if native_archive == 'reserved-boundary':
        blocks = [gate for gate in blocks if '-small-' in gate]
    if route == 'ingress-performance' and event['inputs'].get('ingress_observation_run') == 'shaping':
        blocks = [gate for gate in blocks if gate.startswith('ingress-supplemental-primary-')]
    if route == 'ingress-simulation':
        if not set(INGRESS_SPLIT_GATES) <= set(blocks):
            raise ValueError('The split ingress simulation gates must be registered')
        ingress_scans = list(INGRESS_SPLIT_GATES)
        source = event['inputs'].get('ingress_observation_run', '')
        directed_only = source in ('directed', 'composition', 'format-reset', 'format-turnover',
                                   'component-composition', 'status-double-completion', 'abort-cell-reuse',
                                   'reset-transport-reuse', 'reset-pending-grant', 'disposition-order',
                                   'standalone-lifetime', 'admission-boundaries', 'admission-boundaries-composed',
                                   'staging-geometry', 'zero-unreserved-write')
        if directed_only:
            ingress_scans = []
            if source in ('composition', 'reset-transport-reuse', 'admission-boundaries-composed'):
                blocks = [gate for gate in blocks if gate.startswith(('ingress-sim-store-', 'ingress-sim-ram-'))]
            if source == 'component-composition':
                blocks = [gate for gate in blocks if gate.startswith(('ingress-sim-pools-', 'ingress-sim-standalone-'))]
            if source == 'status-double-completion':
                blocks = [gate for gate in blocks if '-primary-' in gate]
            if source == 'abort-cell-reuse':
                blocks = [gate for gate in blocks if not gate.startswith('ingress-sim-standalone-')]
            if source == 'standalone-lifetime':
                blocks = [gate for gate in blocks if gate.startswith('ingress-sim-standalone-')]
            if source == 'zero-unreserved-write':
                blocks = [gate for gate in blocks if gate.startswith('ingress-sim-store-primary-')]
        elif source:
            ingress_archive = source.removeprefix('small-structural-')
            if ':' in source:
                ingress_scans = list(blocks)
            if source.startswith('small-structural-'):
                ingress_scans = [gate for gate in ingress_scans if '-small-' in gate]
            elif source.count(':') == 2:
                ingress_scans = [gate for gate in ingress_scans
                                 if gate.startswith(('ingress-sim-store-', 'ingress-sim-ram-'))]
            elif source.count(':') == 5:
                ingress_scans = [gate for gate in ingress_scans
                                 if gate.startswith(('ingress-sim-pools-', 'ingress-sim-standalone-'))]
            elif source.count(':') == 6:
                ingress_scans = [gate for gate in ingress_scans if '-primary-' in gate]
            blocks = []
        else:
            blocks = ([] if event['inputs'].get('ingress_split_only') in (True, 'true') else
                      [gate for gate in blocks if gate not in INGRESS_SPLIT_GATES])
    elif ordinary and tier == 3:
        ingress_scans = [gate for gate in INGRESS_SPLIT_GATES if gate in blocks]
        blocks = [gate for gate in blocks if gate not in ingress_scans]
    if not ingress_archive:
        ingress_parts = [dict(gate=gate, part=part) for gate in ingress_scans for part in INGRESS_PARTS]
    if ('scheduler' in selected and tier >= 2
            and event.get('inputs', {}).get('scheduler_safety') == 'composed'):
        blocks.extend(registry['scheduler'].get('composed', []))
    jobs = {job for suite in selected for job in registry[suite]['jobs']} if tier >= 2 else set()
    final = route in ('final', 'normal-final')
    mode = ('archive' if route == 'archive' else 'coverage' if route == 'coverage'
            else 'complete' if MEMORY_TX in jobs or final else 'independent' if tier >= 2 else 'light')
    expected = {'repository': True, 'policy': True, 'prepare': tier > 0,
                'capability': bool(cap), 'block-gates': bool(blocks),
                'ingress-simulation-parts': bool(ingress_parts), 'ingress-simulation-scans': bool(ingress_scans),
                **{job: job in jobs for job in normal_jobs},
                MEMORY_TX: mode in ('complete', 'coverage'), NATIVE_REVIEW: final or mode in ('coverage', 'archive'),
                FINAL_GATE: final}
    matrix = [f'{prefix}-{case}' for prefix, cases in (('capability', cap), ('block-gate', blocks)) for case in cases]
    matrix.extend(f'block-gate-{item["gate"]}-{item["part"]}' for item in ingress_parts)
    matrix.extend(f'block-gate-{gate}-comparison' for gate in ingress_scans)
    if expected[MEMORY_TX]:
        memory_matrix = execution['workflows']['toolchain.yml'][MEMORY_TX]['matrix']
        coverage, complete = [json.loads(value) for value in re.findall(r"'(\[[^']+\])'", memory_matrix['boundary'])]
        boundaries = complete if mode == 'complete' else coverage
        matrix.extend(f'memory-tx-{profile}-l{latency}-{boundary}'
                      for profile in memory_matrix['profile'] for latency in memory_matrix['latency']
                      for boundary in boundaries)
    scopes = {}
    for suite in registry:
        if partial:
            why = 'registered partial campaign' if suite == 'ingress' else 'outside the partial ingress campaign'
        elif suite in selected:
            why = 'complete regression' if tier == 3 else 'affected by registered inputs'
        elif suite == 'memory' and not ordinary:
            why = 'specialized Memory/TX route'
        elif suite not in ordinary_suites:
            why = 'dedicated workflow'
        else:
            why = 'outside the requested tier' if tier < 2 or not ordinary else 'verified independence'
        scopes[suite] = {'requested': (suite == 'ingress' if partial else
                                       suite in selected or (suite == 'memory' and not ordinary)),
                         'reason': why, 'paths': affected[suite]}
    return dict(tier=tier, requested_tier=requested, reason=reason, route=route, capability=cap, block_gates=blocks,
                memory_tx=mode, memory_tx_final=final, expected=expected, matrix=matrix, scopes=scopes,
                ingress_parts=ingress_parts, ingress_scans=ingress_scans, ingress_archive=ingress_archive,
                ingress_native_configuration=native_configuration, ingress_native_archive=native_archive,
                ingress_directed_only=directed_only,
                ingress_formal_focus=formal_focus,
                jobs=sorted(jobs & set(normal_jobs)))


def run_jobs(repository, run_id, token):
    # "latest" includes successful jobs reused from earlier attempts.
    jobs = []
    for page in range(1, 101):
        for attempt in range(3):
            try:
                response = api_request('GET', f'/repos/{repository}/actions/runs/{run_id}/jobs'
                                       f'?filter=latest&per_page=100&page={page}', token)
                break
            except (URLError, TimeoutError) as error:
                if (attempt == 2 or isinstance(error, HTTPError)
                        and error.code not in (429, 500, 502, 503, 504)):
                    raise
                time.sleep(2 ** attempt)
        jobs.extend(response['jobs'])
        if len(response['jobs']) < 100:
            if len(jobs) != response['total_count']:
                raise ValueError('Incomplete GitHub job listing')
            return jobs
    raise ValueError('GitHub job listing exceeded the supported page limit')


def qualification(needs, jobs, scoped_selection=None):
    output = needs.get('policy', {}).get('outputs', {}).get('plan')
    if needs.get('policy', {}).get('result') != 'success' or not output:
        return False, 'FAIL: missing or failed CI policy', None
    try:
        selection = json.loads(output)
    except (TypeError, ValueError):
        return False, 'FAIL: invalid CI policy plan', None
    if not isinstance(selection, dict):
        return False, 'FAIL: invalid CI policy plan', None
    if scoped_selection is not None or selection.get('route') in INGRESS_DISPATCH:
        if selection != scoped_selection:
            return False, 'FAIL: policy plan does not match the dispatched ingress campaign', None
    problems = []
    for name, requested in selection['expected'].items():
        required = 'success' if requested else 'skipped'
        result = needs.get(name, {}).get('result', 'missing')
        if result != required:
            problems.append(f'{name} ({result}, expected {required})')
    required_jobs = {*selection['matrix'], 'repository / repository-contracts', 'repository / python-unit-syntax',
                     'policy', *(('prepare-toolchain',) if selection['expected']['prepare'] else ()),
                     *selection['jobs'],
                     *(job for job in (NATIVE_REVIEW, FINAL_GATE) if selection['expected'][job])}
    actual = {}
    for job in jobs:
        name = re.sub(r' / run$', '', job['name'])
        if (name in required_jobs or re.match(r'^(?:capability-|block-gate-|memory-tx-(?:small|primary)-)', name)
                or scoped_selection is not None and name in selection['expected'] and job['conclusion'] != 'skipped'):
            if job['conclusion'] == 'skipped' and '${{' in name:
                continue
            if name in actual:
                problems.append(f'duplicate job {name}')
            actual[name] = job['conclusion']
    for name in sorted(required_jobs | actual.keys()):
        result = actual.get(name, 'missing')
        if name not in required_jobs:
            problems.append(f'unrequested matrix job {name} ({result})')
        elif result != 'success':
            problems.append(f'{name} ({result}, expected success)')
    if problems:
        return False, 'FAIL: ' + ', '.join(problems), selection
    if scoped_selection is not None:
        return True, ('PARTIAL: the requested ingress jobs completed successfully. '
                      'Complete production qualification remains open.'), selection
    if selection['tier'] <= 1 and selection['route'] == 'normal':
        return True, f'Tier {selection["tier"]} checks passed. Production qualification unrequested.', selection
    return True, 'PASS: all requested jobs executed and passed', selection


def write_summary(message, selection=None, jobs=()):
    from datetime import datetime
    with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as stream:
        stream.write(message + '\n')
        if selection:
            if selection['route'] in INGRESS_DISPATCH:
                stream.write(f'\nPartial campaign **{selection["route"]}**. '
                             f'{len(selection["matrix"])} registered jobs requested.\n\n')
            else:
                stream.write(f'\nRequested tier **{selection["requested_tier"]}**, selected tier **{selection["tier"]}** '
                             f'({selection["route"]}). {selection["reason"]}.\n\n')
            for suite, scope in selection['scopes'].items():
                state = 'selected' if scope['requested'] else 'unrequested'
                stream.write(f'- **{suite}** {state} ({scope["reason"]})')
                if scope['paths']:
                    stream.write(' — ' + ', '.join(json.dumps(path) for path in scope['paths']))
                stream.write('\n')
        for job in jobs:
            if job['name'] in ('full-ci-summary', 'partial-ingress-summary', 'cleanup-handoff'):
                continue
            start, end, queued = (job.get(key) for key in ('started_at', 'completed_at', 'created_at'))
            def duration(first, last):
                if first and last:
                    return str(round((datetime.fromisoformat(last) - datetime.fromisoformat(first)).total_seconds())) + 's'
                return 'unavailable'
            stream.write(f'- {job["name"]} — {job["conclusion"] or job["status"]}, '
                         f'queued {duration(queued, start)}, ran {duration(start, end)}\n')


def main():
    event = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_text())
    name = os.environ['GITHUB_EVENT_NAME']
    root = Path(__file__).resolve().parents[1]
    if os.environ.get('CI_SUMMARY_NEEDS'):
        needs = json.loads(os.environ['CI_SUMMARY_NEEDS'])
        jobs = run_jobs(os.environ['GITHUB_REPOSITORY'], os.environ['GITHUB_RUN_ID'], os.environ['GITHUB_TOKEN'])
        scoped_selection = None
        if name == 'workflow_dispatch' and event.get('inputs', {}).get('ci_tier') in INGRESS_DISPATCH:
            scoped_selection = plan(name, event, None, None, root)
        ok, message, selection = qualification(needs, jobs, scoped_selection)
        print(message)
        write_summary(message, selection, jobs)
        raise SystemExit(0 if ok else 1)
    paths, revisions = None, None
    try:
        if name == 'pull_request':
            revisions = pr_revisions(event, root)
        elif name == 'workflow_dispatch':
            metadata = {'pull_request': {
                'base': {'sha': subprocess.check_output(
                    ['git', 'rev-parse', 'refs/remotes/origin/main'], cwd=root, text=True, timeout=30).strip()},
                'head': {'sha': os.environ['GITHUB_SHA']}}}
            revisions = pr_revisions(metadata, root)
        if revisions:
            paths = paths_between(root, *revisions)
    except (KeyError, TypeError, OSError, ValueError, subprocess.SubprocessError) as error:
        print('Diff unavailable:', error)
    selection = plan(name, event, paths, revisions, root)
    output = {key: selection[key] for key in ('capability', 'block_gates', 'memory_tx', 'memory_tx_final', 'jobs',
                                              'ingress_parts', 'ingress_scans', 'ingress_archive',
                                              'ingress_native_configuration', 'ingress_native_archive',
                                              'ingress_directed_only', 'ingress_formal_focus')}
    output['prepare'] = selection['expected']['prepare']
    output['ingress_partial'] = selection['route'] in INGRESS_DISPATCH
    output['ingress_collection'] = selection['route'] == 'ingress-simulation'
    output['plan'] = selection
    with open(os.environ['GITHUB_OUTPUT'], 'a') as stream:
        for key, value in output.items():
            stream.write(f'{key}={value if isinstance(value, str) else json.dumps(value, ensure_ascii=True)}\n')
    write_summary('CI execution plan', selection)


if __name__ == '__main__':
    main()
