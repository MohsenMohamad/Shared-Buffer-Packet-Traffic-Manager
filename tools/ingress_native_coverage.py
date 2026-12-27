"""Report the exact native point population from successful ingress simulations."""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
from types import SimpleNamespace

from memory_tx_native import coverage_fields, coverage_totals

DEMAND_MIRRORS = {
    'rtl/multi_egress/tm_ingress.sv': {
        '35': ('reserve_cells[]',),
        '43': ('publication.metadata.cells',),
        '51': ('cleanup_released',),
        '56': ('decision[].requested',),
        '67': ('local_decision[].requested',),
        '73': ('cleanup[].owner.cells',),
        '74': ('final_write[].metadata.cells',),
        '76': ('final_record.metadata.cells', 'publication_q.metadata.cells'),
    },
    'rtl/multi_egress/tm_ingress_lane.sv': {
        '20': ('decision.requested',),
        '29': ('final_write.metadata.cells',),
        '33': ('cleanup_q.owner.cells',),
        '88': ('owner[].cells',),
        '104': ('abort_owner.cells', 'granted_owner.cells'),
    },
    'rtl/multi_egress/tm_packet_datapath.sv': {
        '31': ('decision[].requested',),
        '32': ('publication.metadata.cells',),
        '42': ('reserve_cells[]',),
        '56': ('cleanup_released',),
    },
    'rtl/multi_egress/tm_packet_datapath_with_store.sv': {
        '30': ('decision[].requested',),
        '31': ('publication.metadata.cells',),
    },
}
STAGE_POSITION_FIELDS = {
    '73': 'stage_metadata[].position',
    '78': 'position_q',
    '82': 'staged_head.position',
    '101': 'assembly_position',
}
COMMITTED_LENGTH_FIELDS = {
    'rtl/multi_egress/tm_ingress.sv': {
        '43': ('publication.metadata.length',),
        '74': ('final_write[].metadata.length',),
        '76': ('final_record.metadata.length', 'publication_q.metadata.length'),
    },
    'rtl/multi_egress/tm_ingress_lane.sv': {'29': ('final_write.metadata.length',)},
    'rtl/multi_egress/tm_packet_datapath.sv': {
        '24': ('egress[].length',),
        '32': ('publication.metadata.length',),
    },
    'rtl/multi_egress/tm_packet_datapath_with_store.sv': {
        '23': ('egress[].length',),
        '31': ('publication.metadata.length',),
    },
}
UNPOPULATED_SOURCE_FIELDS = {
    ('rtl/multi_egress/tm_ingress.sv', '74'): 'final_write[].metadata.source',
    ('rtl/multi_egress/tm_ingress_lane.sv', '29'): 'final_write.metadata.source',
}
MATERIALIZED_COUNT_FIELDS = {
    'rtl/multi_egress/tm_ingress.sv': {'73': ('cleanup[].remaining',)},
    'rtl/multi_egress/tm_ingress_lane.sv': {
        '33': ('cleanup_q.remaining',),
        '83': ('chain_q.assigned', 'chain_after_write.assigned'),
    },
}


def in_scope(name):
    path = Path(name)
    return 'rtl' in path.parts and path.stem.startswith(('tm_ingress', 'tm_packet_datapath'))


def admission_toggle_exclusion(line, observation, ports, max_frame_cells):
    signal, _, direction = observation.rpartition(':')
    if direction not in ('0->1', '1->0'):
        return None
    mask_limit = 1 << ports
    if line in ('57', '58'):
        pattern = (r'scenario_grant\[(\d+)\]\[(\d+)\]' if line == '57' else
                   r'scenario_reason\[(\d+)\]\[(\d+)\]\[[0-2]\]')
        entry = re.fullmatch(pattern, signal)
        if entry:
            port, earlier = map(int, entry.groups())
            if port < ports and earlier < mask_limit and earlier & (1 << port):
                return (f'The earlier-grant mask {earlier:#x} contains the current ingress {port}. '
                        'Elaboration selects g_unused, with grant zero and reason COMMITTED (zero).')
    if line in ('55', '56'):
        pattern = (r'(?:used_cells|used_shared)\[(\d+)\]\[(\d+)\]' if line == '55' else
                   r'used_on_queue\[(\d+)\]\[(\d+)\]\[(\d+)\]')
        entry = re.fullmatch(pattern, signal)
        if entry:
            indices = tuple(map(int, entry.groups()))
            if line == '56' and indices[0] >= ports:
                return None
            mask, bit_index = indices[-2:]
            bound = mask.bit_count() * max_frame_cells
            if mask < mask_limit and bit_index >= bound.bit_length():
                return (f'The elaborated mask {mask:#x} includes {mask.bit_count()} ingresses. '
                        f'Each valid length contributes at most {max_frame_cells} cells. '
                        f'Queue filtering and protected-credit subtraction cannot exceed the demand bound {bound}.')
    patterns = {'17': r'decision\[(\d+)\]\.requested\[(\d+)\]',
                '19': r'reserve_cells\[(\d+)\]\[(\d+)\]',
                '51': r'header\[(\d+)\]\.cells\[(\d+)\]',
                '270': r'physical_decision\[(\d+)\]\.requested\[(\d+)\]'}
    if line in patterns:
        entry = re.fullmatch(patterns[line], signal)
        if entry:
            port, bit_index = map(int, entry.groups())
            if port < ports and bit_index >= max_frame_cells.bit_length():
                return (f'Validated frame lengths produce at most {max_frame_cells} cells per header. '
                        'Raw invalid metadata produces no high demand bits, and the dense merge preserves zero bits.')
    if line == '270':
        entry = re.fullmatch(r'physical_decision\[(\d+)\]\.ingress\[(\d+)\]', signal)
        if entry:
            port, bit_index = map(int, entry.groups())
            if port < ports and bit_index < (ports - 1).bit_length() and not port & (1 << bit_index):
                return f'This bit of the physical decision ingress field is tied to zero for elaborated port {port}.'
    return None


def exclusion(point, parameters):
    """Apply reviewed elaboration and contract bounds to exact production points."""
    if parameters.get('production_revision') != '93aa7e8262b7733addc23b9d9189385547d41115':
        return None
    capacity = {'small': 16, 'primary': 1024}.get(parameters.get('profile'))
    if capacity is None:
        return None
    ports, max_frame_cells = (2, 3) if capacity == 16 else (4, 24)
    line, kind, observation = point.get('l'), point['t'], point['o']
    mirrors = DEMAND_MIRRORS.get(point['f'], {}).get(line, ())
    committed_lengths = COMMITTED_LENGTH_FIELDS.get(point['f'], {}).get(line, ())
    unpopulated_source = UNPOPULATED_SOURCE_FIELDS.get((point['f'], line))
    materialized_counts = MATERIALIZED_COUNT_FIELDS.get(point['f'], {}).get(line, ())
    stage_position = (STAGE_POSITION_FIELDS.get(line) if point['f'] == 'rtl/multi_egress/tm_ingress_lane.sv'
                      else None)
    if kind == 'toggle' and (mirrors or stage_position or committed_lengths or unpopulated_source or materialized_counts):
        entry = re.fullmatch(r'(.+)\[(\d+)\]:(?:0->1|1->0)', observation)
        if entry:
            bit = int(entry[2])
            signal = re.sub(r'\[\d+\]', '[]', entry[1])
            if signal in mirrors and bit >= max_frame_cells.bit_length():
                return (f'Validated frame length bounds each original reservation to {max_frame_cells} cells. '
                        'This declaration carries a copy of that demand, an original owner credit, or zero.')
            if signal == stage_position and bit >= (max_frame_cells - 1).bit_length():
                return (f'Unbounded stage-position-range proof 52106685846 bounds receive and closed '
                        f'positions to 0..{max_frame_cells - 1}. Assembly copies the receive position or zero. '
                        'The staged-head array mux copies entries written only on closure. '
                        'The native model initializes unwritten entries to zero.')
            if signal in committed_lengths and bit >= (max_frame_cells * 64).bit_length():
                return (f'Admission validates frame length before installing an owner. A completed frame carries '
                        f'that original length, at most {max_frame_cells * 64} bytes, through the final record, '
                        'publication and TX. Invalid header lengths remain visible on rejection and status paths.')
            if signal == unpopulated_source:
                return ('The lane final-write record leaves source at its assigned zero default. '
                        'The separate final record installs the physical ingress when it selects that lane.')
            if signal in materialized_counts and bit >= max_frame_cells.bit_length():
                return (f'Unbounded receiving-physical-count proof 52140497482 bounds stored and offered '
                        f'chain counts and installed cleanup counts to 0..{max_frame_cells}. '
                        'The ingress-level cleanup array mirrors the lane outputs.')
    if point['f'] != 'rtl/multi_egress/tm_ingress_admission.sv':
        return None
    if kind == 'toggle':
        reason = admission_toggle_exclusion(line, observation, ports, max_frame_cells)
        if reason:
            return reason
    if line == '52' and kind == 'toggle':
        bit = re.fullmatch(r'(deficit_tree|minimum_tree)\[\d+\]\[(\d+)\]:(?:0->1|1->0)', observation)
        if bit and int(bit[2]) >= capacity.bit_length():
            if bit[1] == 'deficit_tree':
                return ('Each deficit is bounded by its sampled protected minimum and fixed mode stores zero. '
                        f'Every subtree sum is bounded by the contractual sum of protected minima ({capacity} cells).')
            return (f'Each subtree sums a subset of nonnegative configured protected minima, whose legal '
                    f'total is at most {capacity} cells.')
    if line in ('188', '189') and kind == 'toggle':
        fields = 'after_reserve|excess' if line == '188' else 'used_alpha|threshold_cost'
        arithmetic = re.fullmatch(
            r'g_classify\[(\d+)\]\.g_earlier\[(\d+)\]\.g_possible\.'
            rf'({fields})\[(\d+)\]:(?:0->1|1->0)', observation,
        )
        if arithmetic:
            port, earlier, signal, bit_index = arithmetic.groups()
            port, earlier = int(port), int(earlier)
            if port < ports and earlier < (1 << ports) and not earlier & (1 << port):
                # A hypothetical mask can include its current header and all
                # earlier headers, even if the physical batch would reject.
                # The old H is bounded by the conserved pool and legal Q8.8
                # codes are capped at 4096. Subtracting protection only lowers
                # excess and the number of new shared cells.
                demand_bound = (earlier.bit_count() + 1) * max_frame_cells
                shared_product_bound = 4096 * demand_bound
                sum_bound = capacity + demand_bound
                bound = {'after_reserve': sum_bound, 'excess': sum_bound, 'used_alpha': shared_product_bound,
                         'threshold_cost': (sum_bound << 8) + shared_product_bound}[signal]
                if int(bit_index) >= bound.bit_length():
                    return (f'This elaborated mask includes at most {demand_bound} demanded cells. The legal '
                            f'held-credit bound {capacity} and alpha cap 4096 bound {signal} by {bound}.')
    if ((line == '91' and kind == 'branch' and observation == 'cond_else') or
            (line == '90' and kind == 'expr' and re.fullmatch(
                r'\(\(minimum_tree\[[^\n]+\] <= N_CELL\[\d+:0\]\)==0\) => 0', observation))):
        return f'The root sums all configured protected minima. The legal total is at most {capacity} cells.'
    return None


def read_database(database):
    points = {}
    with database.open() as stream:
        for line in stream:
            if not line.startswith("C '"):
                continue
            key, count = line[3:].rsplit("' ", 1)
            if key in points or int(count) < 0:
                raise ValueError(f'Invalid or duplicate coverage point in {database}')
            points[key] = int(count)
    return points


def review(database, artifact, parameters):
    points = defaultdict(dict)
    for key, count in read_database(database).items():
        metadata = coverage_fields(key)
        if in_scope(metadata.get('f', '')) and metadata.get('t') in ('line', 'branch', 'expr', 'toggle'):
            points[Path(metadata['f']).stem][key] = count
    if not points:
        raise ValueError('No native coverage points in the production ingress scope')
    unresolved = []
    excluded = []
    summary = {}
    for module, entries in sorted(points.items()):
        adjusted = {}
        module_excluded, module_unresolved = 0, 0
        for key, count in entries.items():
            point = coverage_fields(key)
            reason = exclusion(point, parameters)
            if reason and count != 0:
                raise ValueError(f'Checked native hit contradicts an exclusion: {point}')
            if count == 0:
                if reason:
                    excluded.append({**point, 'reason': reason})
                    module_excluded += 1
                    continue
                unresolved.append(point)
                module_unresolved += 1
            adjusted[key] = count
        summary[module] = {'raw': coverage_totals(entries), 'adjusted': coverage_totals(adjusted),
                           'exclusions': module_excluded, 'unresolved': module_unresolved}
    families = Counter()
    for point in unresolved:
        label, direction = point['o'], None
        if point['t'] == 'toggle':
            label, direction = label.rsplit(':', 1)
            label = re.sub(r'\[\d+\]', '[]', label)
        families[(Path(point['f']).stem, point['h'], point['t'], label, direction)] += 1
    ranked = [dict(module=module, hierarchy=hierarchy, kind=kind, signal=label,
                   direction=direction, unresolved=count)
              for (module, hierarchy, kind, label, direction), count in families.most_common()]
    artifact.write_text(json.dumps({'parameters': parameters, 'module_totals': summary,
                                    'excluded_points': excluded,
                                    'ranked_unresolved_families': ranked,
                                    'unresolved_points': unresolved}, indent=2) + '\n')
    return len(unresolved)


def read_archive(directory, parameters, extension):
    from multi_egress_ingress import cases, NATIVE_CONFIGURATION, REGISTRY

    config = f"store-{parameters['profile']}-l{parameters['latency']}"
    binding_path, = directory.rglob('candidate-identity/manifest.json')
    run = binding_path.parent.parent
    binding = json.loads(binding_path.read_text())
    summary = json.loads((run / 'summary.json').read_text())
    native = run / f'{config}-native-review'
    archive_review = json.loads((native / 'points.json').read_text())
    revision = (directory / 'revision').read_text().strip()
    identity = ('dv_revision', 'production_revision', 'effective_tree')
    if (binding['result'] != 'PASS' or binding['dirty'] or binding['dv_revision'] != revision or
            binding['production_revision'] != parameters['production_revision'] or
            not re.fullmatch(r'[0-9a-f]{40}', binding['effective_tree']) or archive_review['parameters'] != parameters):
        raise ValueError(f'Native source identity mismatch in {directory.name}')
    registry = json.loads((Path(__file__).resolve().parents[1] / REGISTRY).read_text())
    args = SimpleNamespace(workload=NATIVE_CONFIGURATION if extension else None, seed=None, directed=False,
                           smoke=False, performance=False, supplemental_performance=False, native_coverage=False)
    expected = {}
    for workload, seed, edges, replay in cases(args, registry, 'store', parameters['profile']):
        name = f'{config}-{workload}-{seed}'
        expected[name] = dict(workload=workload, seed=seed, active_edges=edges)
        if replay:
            expected[f'{name}-replay'] = expected[name]
    administrative = {'candidate-identity', f'{config}-build', f'{config}-native-review'}
    seen = set()
    baselines = set()
    for row in summary['cases']:
        name, result = row['test'], row['result']
        if name in seen or Path(name).name != name:
            raise ValueError(f'Duplicate or invalid archived case {name}')
        seen.add(name)
        if name == f'{config}-native-review':
            if result not in ('PASS', 'FAIL'):
                raise ValueError(f'Native review did not complete in {directory.name}')
            continue
        manifest = json.loads((run / name / 'manifest.json').read_text())
        if result != 'PASS' or manifest['result'] != 'PASS' or manifest['test'] != name or manifest['dirty']:
            raise ValueError(f'Unchecked native archive case {name}')
        if name == 'candidate-identity':
            continue
        if any(manifest[key] != binding[key] for key in identity) or manifest.get('mutation'):
            raise ValueError(f'Native archive case has mismatched source or a mutation: {name}')
        if name in administrative:
            continue
        if name not in expected or manifest.get('parameters') != expected[name]:
            raise ValueError(f'Native archive case differs from the registered stimulus: {name}')
        if not name.endswith('-replay'):
            if not manifest['artifacts'].get('native_coverage'):
                raise ValueError(f'Native archive case lacks a matching checked database: {name}')
            baselines.add(name)
    if seen != administrative | expected.keys() or not baselines:
        raise ValueError(f'Incomplete native archive case population in {directory.name}')
    points = read_database(native / 'combined.dat')
    return {**{key: binding[key] for key in identity}, 'run': directory.name, 'baselines': len(baselines)}, points


def merge_archives(baseline, extension, output, parameters):
    left, original = read_archive(baseline, parameters, extension=False)
    right, additional = read_archive(extension, parameters, extension=True)
    if left['run'] == right['run'] or original.keys() != additional.keys() or not original:
        raise ValueError('Native archives have duplicate runs or different point populations')
    output.mkdir(parents=True)
    database = output / 'combined.dat'
    with database.open('w') as stream:
        stream.write('# SystemC::Coverage-3\n')
        for key, count in original.items():
            stream.write(f"C '{key}' {count + additional[key]}\n")
    missing = review(database, output / 'points.json', parameters)
    (output / 'merge-summary.json').write_text(json.dumps({
        'sources': [left, right], 'parameters': parameters, 'point_population': len(original),
        'changed_point_population': 0, 'lost_hits': 0,
        'new_hits': sum(count == 0 and additional[key] > 0 for key, count in original.items()),
        'unexplained_points': missing, 'native_coverage': 'FAIL' if missing else 'PASS',
    }, indent=2) + '\n')
    print(f'Native archive merged for {parameters["profile"]}/L={parameters["latency"]}: {missing} unexplained points')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Merge two checked native ingress archives')
    parser.add_argument('--baseline', type=Path, required=True)
    parser.add_argument('--extension', type=Path, required=True)
    parser.add_argument('--profile', choices=('small', 'primary'), required=True)
    parser.add_argument('--latency', type=int, choices=(1, 2), required=True)
    parser.add_argument('--rtl', required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    merge_archives(args.baseline, args.extension, args.output, {
        'profile': args.profile, 'latency': args.latency, 'boundary': 'store', 'production_revision': args.rtl,
    })
