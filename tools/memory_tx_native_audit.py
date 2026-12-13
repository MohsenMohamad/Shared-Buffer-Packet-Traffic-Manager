"""Audit native coverage snapshots from the isolated production campaigns."""
import argparse
from collections import Counter
import gzip
import json
from pathlib import Path
import re

from memory_tx_identity import registered_merge, verified_coverage_pair
from memory_tx_native import coverage_fields, coverage_totals, summarize_families


COMPOSED = 'memory_tx_bench.candidate.g_composed.system'
POOLED = 'memory_tx_bench.candidate.g_pooled.pooled.system'
STANDALONE = 'memory_tx_bench.candidate.g_standalone'
CONFIGS = {(profile, latency, stage) for profile in ('primary', 'small')
           for latency in (1, 2) for stage in 'ABC'}
NEXT_STIMULUS = {
    'inactive policy configuration': 'Exercise complementary legal policy values through the idle wrapper pins.',
    'address, descriptor or link turnover': 'Hold lower ranks live, vary real allocation order, and rotate lane and queue drain order.',
    'owner metadata or partial beat': 'Publish complementary metadata and legal length boundaries as active and successor frames on each lane.',
    'payload movement': 'Use complementary and walking-bit cells across physical slot and bank turnover.',
    'resource or traversal range': 'Fill and drain each queue at the reachable count boundaries and exhaust the descriptor pool.',
    'ownership or simultaneous transitions': 'Align issue, capture, promotion, retirement and cleanup on legal production edges.',
    'unconfirmed signal context': 'Trace the production driver, then target its missing edge in the owning stage or prove its configuration constraint.',
}


def local_key(point, prefix):
    keys = dict(point)
    hierarchy = keys.get('h', '')
    if hierarchy == prefix or hierarchy.startswith(prefix + '.'):
        keys['h'] = hierarchy.removeprefix(prefix)
    else:
        wrapper = prefix.removesuffix('.system')
        store = wrapper + '.store'
        if prefix not in (COMPOSED, POOLED) or not (hierarchy == store or hierarchy.startswith(store + '.')):
            return None
        keys['h'] = hierarchy.removeprefix(wrapper)
    return tuple(sorted(keys.items()))


def portable_payload(point):
    # Credit, address, ownership, and configuration remain at their boundary.
    # The B and C system reuse this exact serializer mux and these RAM datapaths.
    signal = point['o'].split(':', 1)[0]
    module = Path(point['f']).stem
    return point['t'] == 'toggle' and bool(
        (module == 'tm_tx_serializer' and re.fullmatch(r'(?:payload|offer\.beat\.data)\[\d+\]', signal)) or
        (module in ('tm_payload_flat', 'tm_payload_banked', 'tm_payload_store') and
         re.fullmatch(r'(?:read_data|write_command\.data)\[\d+\]', signal)))


def compatible(left, right):
    return (all(left[field] == right[field] for field in
                ('candidate_revision', 'dv_revision', 'verilator_sha256', 'uvm_filter')) and
            all(left['parameters'][field] == right['parameters'][field] for field in ('profile', 'latency')))


def correspondence(pooled, composed, standalone, allow_credit=True):
    def index(catalog, prefix):
        if not compatible(pooled, catalog):
            raise ValueError('A/B/C inputs differ in candidate, instrumentation or configuration')
        indexed = {}
        for key, count in catalog['points'].items():
            point = coverage_fields(key)
            normalized = local_key(point, prefix)
            if normalized:
                indexed[normalized] = (point, count)
        return indexed

    reference = index(composed, COMPOSED)
    earlier = index(standalone, STANDALONE)
    rows = []
    for point in pooled['unhit']:
        native = {k: v for k, v in point.items() if k not in ('disposition', 'evidence')}
        normalized = local_key(native, POOLED)
        source_b, count_b = reference.get(normalized, (None, 0))
        source_a, count_a = earlier.get(normalized, (None, 0))
        relation = ('B-hit' if count_b else 'A-hit' if count_a else 'earlier-unhit' if
                    source_a or source_b else 'no-identical-earlier-point')
        credit = allow_credit and count_b > 0 and point['disposition'] == 'unresolved' and portable_payload(point)
        rows.append(dict(point=point, reference_a=source_a, reference_b=source_b, relation=relation,
                         reference_a_hit=count_a > 0, reference_b_hit=count_b > 0,
                         credit=credit, evidence=(
                             'Identical local serializer/array datapath, native location and parameter page under tm_memory_tx_system.'
                             if credit else None)))
    return rows


def baseline_rows(root):
    rows = {}
    for path in sorted(root.rglob('code-coverage.json')):
        config = re.fullmatch(r'multi-egress-memory-tx-candidate-(primary|small)-l([12])-([ABC])-\w+', path.parent.name)
        if config:
            key = config[1], int(config[2]), config[3]
            if key in rows:
                raise ValueError(f'Duplicate baseline report {key}')
            report = json.loads(path.read_text())
            manifest = json.loads((path.parent / 'native-coverage-collection' / 'manifest.json').read_text())
            build = json.loads((path.parent / 'uvm-build' / 'manifest.json').read_text())
            report['candidate_revision'] = manifest['candidate_revision']
            report['dv_revision'] = manifest['dv_revision']
            report['uvm_filter'] = build['coverage_configuration_sha256']
            report['verilator_sha256'] = build['build_tool_identities']['verilator']['sha256']
            report['build'] = build
            catalog = path.parent / 'native-points.json.gz'
            if catalog.is_file():
                with gzip.open(catalog, 'rt') as stream:
                    report['native_points'] = json.load(stream)
            rows[key] = report
    if rows.keys() != CONFIGS:
        raise ValueError('Required A/B/C baseline reports are missing')
    return rows


def point_key(point):
    return tuple(sorted((k, v) for k, v in point.items() if k not in ('disposition', 'evidence')))


def archived_catalog(prior, current):
    for field in ('uvm_filter', 'verilator_sha256'):
        if prior[field] != current[field]:
            raise ValueError(f'Archived and current {field} differ for {current["parameters"]}')
    misses = {point_key(point) for point in prior['unhit']}
    equivalence = None
    cross_commit = prior['candidate_revision'] != current['candidate_revision']
    if cross_commit:
        if 'native_points' not in prior:
            raise ValueError('Cross-commit comparison requires the complete archived native catalog')
        equivalence = verified_coverage_pair(prior['build'], current['build'], prior['native_points'],
                                             current, registered_merge())
    if saved := prior.get('native_points'):
        if (not compatible(saved, dict(current, dv_revision=prior['dv_revision'],
                                       candidate_revision=prior['candidate_revision'])) or
                saved['points'].keys() != current['points'].keys()):
            raise ValueError(f'Archived native keys or provenance differ for {current["parameters"]}')
        points = saved['points']
        if {point_key(coverage_fields(key)) for key, value in points.items() if not value} != misses:
            raise ValueError(f'Archived native misses disagree for {current["parameters"]}')
    else:
        # Early compact archives contain every zero. Reconstruct their hit mask
        # against the current native universe and reconcile each original total.
        points = {key: int(point_key(coverage_fields(key)) not in misses) for key in current['points']}
    if coverage_totals(points) != prior['denominators']:
        raise ValueError(f'Archived point universe differs for {current["parameters"]}')
    return dict(current, dv_revision=prior['dv_revision'], candidate_revision=prior['candidate_revision'],
                unhit=prior['unhit'], points=points, production_equivalence=equivalence)


def review(baseline, catalogs):
    archived = {config: archived_catalog(baseline[config], catalog) for config, catalog in catalogs.items()}
    snapshots = []
    raw_points = []
    for config, catalog in sorted(catalogs.items()):
        prior = baseline[config]
        points = catalog['unhit']
        before = {point_key(row) for row in prior['unhit']}
        after = {point_key(row) for row in points}
        native = coverage_totals(catalog['points'])
        allocations = correspondence(catalog, catalogs[config[0], config[1], 'B'],
                                     catalogs[config[0], config[1], 'A']) if config[2] == 'C' else []
        baseline_allocations = correspondence(archived[config], archived[config[0], config[1], 'B'],
                                              archived[config[0], config[1], 'A'],
                                              allow_credit=False) if config[2] == 'C' else []
        backed = {point_key(item['point']) for item in allocations if item['credit']}
        remaining = [row for row in points if row['disposition'] == 'unresolved' and point_key(row) not in backed]
        # Compare exact native point keys, exposing changes for review even when
        # a new elaboration changes the instrumented point universe.
        known_hit = {point_key(coverage_fields(k)) for k, count in catalog['points'].items() if count}
        recovered = before & known_hit
        new_misses = after - before
        excluded = {point_key(row) for row in points if row['disposition'] != 'unresolved'}
        adjusted = coverage_totals({key: count for key, count in catalog['points'].items()
                                    if count or point_key(coverage_fields(key)) not in excluded})
        raw_points.extend(dict(configuration=config, **row) for row in remaining)
        snapshots.append(dict(configuration=config, baseline=prior['denominators'], raw=native,
                              after_exclusions=adjusted, lost=len(new_misses),
                              baseline_candidate_revision=prior['candidate_revision'],
                              baseline_dv_revision=prior['dv_revision'],
                              baseline_families=summarize_families([p for p in prior['unhit']
                                                                   if p['disposition'] == 'unresolved']),
                              previous_misses_now_hit=len(recovered), new_misses=[dict(key) for key in sorted(new_misses)],
                              earlier_miss_missing_from_universe=len(before-known_hit-after),
                              cross_boundary=dict(Counter(row['relation'] for row in allocations)),
                              baseline_cross_boundary=dict(Counter(row['relation'] for row in baseline_allocations
                                                                   if row['point']['disposition'] == 'unresolved')),
                              justified_exclusions=dict(Counter(row['disposition'] for row in points
                                                               if row['disposition'] != 'unresolved')),
                              cross_boundary_credit=len(backed), unresolved=len(remaining),
                              families=summarize_families(remaining), correspondence=allocations,
                              baseline_correspondence=[row for row in baseline_allocations
                                                       if row['point']['disposition'] == 'unresolved']))
    unexplained = sum(row['unresolved'] for row in snapshots)
    lost = sum(row['lost'] for row in snapshots)
    families = summarize_families(raw_points)
    for row in families:
        row['proposed_resolution'] = NEXT_STIMULUS[row['suspected_cause']]
    baseline_identities = {(row['baseline_candidate_revision'], row['baseline_dv_revision'])
                           for row in snapshots}
    if len(baseline_identities) != 1:
        raise ValueError('Archived configurations differ in candidate or DV revision')
    baseline_candidate, baseline_dv = baseline_identities.pop()
    return dict(verdict='COVERAGE HOLD' if unexplained or lost else 'COVERAGE PASS',
                unresolved=unexplained, lost=lost, configurations=snapshots, families=families,
                baseline_candidate_revision=baseline_candidate, baseline_dv_revision=baseline_dv,
                production_equivalence=next(iter(archived.values()))['production_equivalence'],
                baseline_families=summarize_families([p for report in baseline.values() for p in report['unhit']
                                                      if p['disposition'] == 'unresolved']))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('baseline', type=Path)
    parser.add_argument('catalogs', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    catalogs = {}
    for path in sorted(args.catalogs.rglob('native-points.json.gz')):
        with gzip.open(path, 'rt') as stream:
            data = json.load(stream)
        data['build'] = json.loads((path.parent / 'uvm-build' / 'manifest.json').read_text())
        cfg = data['parameters']
        key = cfg['profile'], cfg['latency'], cfg['stage']
        if key in catalogs:
            raise ValueError(f'Duplicate native catalog {key}')
        catalogs[key] = data
    if catalogs.keys() != CONFIGS:
        raise ValueError('Required A/B/C follow-up catalogs are missing')
    identities = {(catalog['candidate_revision'], catalog['dv_revision']) for catalog in catalogs.values()}
    if len(identities) != 1:
        raise ValueError('Follow-up catalogs differ in candidate or DV revision')
    candidate_revision, coverage_dv_revision = identities.pop()
    report = review(baseline_rows(args.baseline), catalogs)
    report.update(candidate_revision=candidate_revision, coverage_dv_revision=coverage_dv_revision)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + '\n')
    print(f"{report['verdict']} ({report['unresolved']} unresolved points) {args.output}")
    if report['lost']:
        raise SystemExit(f"{report['lost']} previously hit native points became unhit")


if __name__ == '__main__':
    main()
