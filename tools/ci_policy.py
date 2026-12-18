#!/usr/bin/env python3
"""Select hosted suites from event metadata and the complete PR merge-base diff."""
import json
import os
from pathlib import Path
import re
import subprocess

from hdl_dependencies import GitInputs
from memory_tx_identity import dependency_snapshot

# Only orientation/prose documents are cosmetic. Never allow all docs or *.md.
COSMETIC = frozenset(('README.md',))
REQUIRED = ('repository', 'policy', 'prepare', 'capability', 'pool-preparation',
            'queue-qualification', 'ingress-preparation')
MEMORY_TX = 'memory-tx-qualification'
FINAL_GATE = 'memory-tx-final-gate'
NATIVE_REVIEW = 'memory-tx-native-review'
DEDICATED_BRANCH = 'dv/multi-egress-memory-tx-qualification'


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


def decision(name, event, paths=None, complete=False):
    if name == 'workflow_dispatch':
        inputs = event.get('inputs', {})
        if inputs.get('memory_tx_native_baseline') and inputs.get('memory_tx_native_source'):
            return False, 'native coverage archive review requested'
    if name in ('push', 'workflow_dispatch'):
        return True, 'main push or manual request'
    if name != 'pull_request':
        raise ValueError('Unsupported CI event: ' + name)
    action = event.get('action')
    labels = {label['name'] for label in event['pull_request'].get('labels', [])}
    if action == 'labeled':
        requested = event.get('label', {}).get('name') == 'full-ci'
        return requested, 'full-ci label request' if requested else 'unrelated label; no request'
    if action == 'ready_for_review':
        return True, 'ready-for-review request'
    if action not in ('opened', 'synchronize', 'reopened'):
        raise ValueError('Unsupported PR action: ' + str(action))
    if 'full-ci' in labels:
        return True, 'persistent full-ci request'
    if event['pull_request'].get('head', {}).get('ref') == DEDICATED_BRANCH:
        return True, 'dedicated Memory/TX qualification'
    if event['pull_request'].get('draft', False):
        return False, 'unlabeled draft iteration'
    if not complete or not paths:
        return True, 'incomplete diff; conservatively substantive'
    substantive = any(path not in COSMETIC for path in paths)
    return substantive, 'substantive PR diff' if substantive else 'allowlisted prose-only PR diff'


def dependency_impact(paths, revisions, root, analyze, known_independent):
    """Classify a suite using both snapshots and conservative path ownership."""
    if not paths or not revisions:
        return True, 'complete dependency diff unavailable', []
    changed = sorted(set(paths))
    try:
        base, head = (GitInputs(root, revision) for revision in revisions)
        dependencies = analyze(base, root) | analyze(head, root)
    except (KeyError, OSError, ValueError, SyntaxError, subprocess.SubprocessError) as error:
        detail = str(error).partition('\n')[0]
        return True, f'dependency analysis uncertain ({detail})', changed
    relevant = [path for path in changed if path in dependencies or not known_independent(path, base, head)]
    if relevant:
        return True, 'qualified dependencies, shared infrastructure or unclassified paths changed', relevant
    return False, 'complete base/head dependency analysis verified independence', []


def memory_tx_inputs(inputs, root):
    snapshot = dependency_snapshot(inputs, root)
    return {path for source_set in snapshot.values() for path in source_set}


def memory_tx_independent(path, base, head):
    if path in COSMETIC:
        return True
    if path.startswith('rtl/') and Path(path).suffix in ('.sv', '.svh', '.v', '.vh'):
        # The qualified compilers use explicit sources and literal includes.
        # Neither a new module nor a removed unused header changes that closure.
        return all(tree.entries.get(path, ('100644',))[0] in ('100644', '100755')
                   for tree in (base, head))
    return False


def memory_tx_decision(name, event, full, paths, revisions, root):
    inputs = event.get('inputs', {})
    final = inputs.get('memory_tx_final_qualification') in (True, 'true')
    baseline = inputs.get('memory_tx_native_baseline')
    archive = inputs.get('memory_tx_native_source')
    if name == 'workflow_dispatch' and archive and (not baseline or final):
        raise ValueError('Historical archive review requires a baseline and a separate dispatch')
    if name == 'workflow_dispatch' and baseline and archive:
        return 'archive', False, 'historical native evidence replay requested', []
    if not full:
        return 'light', False, 'full hardware CI was not requested', []
    if name == 'workflow_dispatch' and baseline and not final:
        return 'coverage', False, 'native coverage-only A/B/C matrix requested', []
    requested, reason, changed = dependency_impact(paths, revisions, root, memory_tx_inputs,
                                                  memory_tx_independent)
    if name == 'push':
        return 'complete', False, 'main pushes require the complete matrix', changed
    if name == 'workflow_dispatch':
        return 'complete', final, 'explicit complete regression dispatch', changed
    pr = event['pull_request']
    if pr.get('head', {}).get('ref') == DEDICATED_BRANCH:
        return 'complete', True, 'dedicated Memory/TX qualification', changed
    if any(label['name'] == 'full-ci' for label in pr.get('labels', [])) or (
            event.get('action') == 'labeled' and event.get('label', {}).get('name') == 'full-ci'):
        return 'complete', False, 'explicit full-ci label request', changed
    return ('complete' if requested else 'independent'), False, reason, changed


def qualification(needs):
    policy = needs.get('policy', {})
    outputs = policy.get('outputs', {})
    full, matrix, final = (outputs.get(key) for key in ('full', 'memory_tx', 'memory_tx_final'))
    if (policy.get('result') != 'success' or full not in ('true', 'false') or
            final not in ('true', 'false') or
            matrix not in (('complete', 'independent') if full == 'true' else ('light',)) or
            (final == 'true' and matrix != 'complete')):
        return False, 'FAIL: missing, failed or inconsistent policy decision'
    expected = {job: 'success' for job in REQUIRED}
    if full == 'false':
        expected.update({job: 'skipped' for job in REQUIRED[2:]})
    expected[MEMORY_TX] = 'success' if matrix == 'complete' else 'skipped'
    expected[FINAL_GATE] = expected[NATIVE_REVIEW] = 'success' if final == 'true' else 'skipped'
    mismatches = []
    for job, required in expected.items():
        result = needs.get(job, {}).get('result', 'missing')
        if result != required:
            mismatches.append(f'{job} ({result}, expected {required})')
    if mismatches:
        return False, 'FAIL: ' + ', '.join(mismatches)
    if matrix == 'light':
        return True, 'NOT_REQUESTED: light checks succeeded'
    if matrix == 'independent':
        return True, 'PASS: requested hardware suites succeeded. Memory/TX NOT_REQUESTED (verified independence)'
    return True, 'PASS: requested hardware suites succeeded. Complete Memory/TX matrix executed and passed'


def write_summary(message, mode=None, reason=None, changes=()):
    with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as stream:
        stream.write(message + '\n')
        if mode:
            stream.write(f'\nMemory/TX selection: **{mode}** ({reason}).\n')
            if changes:
                stream.write('\nRelevant changed inputs:\n\n\x60\x60\x60text\n')
                stream.write('\n'.join(json.dumps(path, ensure_ascii=True) for path in changes))
                stream.write('\n\x60\x60\x60\n')


def main():
    if os.environ.get('CI_SUMMARY_NEEDS'):
        needs = json.loads(os.environ['CI_SUMMARY_NEEDS'])
        ok, message = qualification(needs)
        print(message)
        outputs = needs.get('policy', {}).get('outputs', {})
        write_summary(message, outputs.get('memory_tx'), outputs.get('memory_tx_reason'),
                      json.loads(outputs.get('memory_tx_changes') or '[]'))
        raise SystemExit(0 if ok else 1)
    event = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_text())
    name = os.environ['GITHUB_EVENT_NAME']
    root = Path(__file__).resolve().parents[1]
    paths, revisions = None, None
    if name == 'pull_request':
        try:
            revisions = pr_revisions(event, root)
            paths = paths_between(root, *revisions)
        except (KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            print('Diff unavailable; treating as substantive:', error)
    full, reason = decision(name, event, paths, paths is not None)
    mode, final, matrix_reason, changes = memory_tx_decision(name, event, full, paths, revisions, root)
    print(f'Full CI requested: {full}; {reason}. Memory/TX: {mode}; {matrix_reason}.')
    with open(os.environ['GITHUB_OUTPUT'], 'a') as stream:
        stream.write(f'full={str(full).lower()}\nmemory_tx={mode}\nmemory_tx_final={str(final).lower()}\n')
        stream.write(f'memory_tx_reason={matrix_reason}\nmemory_tx_changes={json.dumps(changes)}\n')
    write_summary(f'Full CI requested: **{full}** ({reason}).', mode, matrix_reason, changes)


if __name__ == '__main__':
    main()
