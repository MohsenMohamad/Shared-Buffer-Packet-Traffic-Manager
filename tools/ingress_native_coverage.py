"""Report the exact native point population from successful ingress simulations."""

from collections import defaultdict
import json
from pathlib import Path
import re

from memory_tx_native import coverage_fields, coverage_totals


def in_scope(name):
    path = Path(name)
    return 'rtl' in path.parts and path.stem.startswith(('tm_ingress', 'tm_packet_datapath'))


def exclusion(point, parameters):
    """Apply the contract bound to the reviewed production reduction tree."""
    if (parameters.get('production_revision') != '93aa7e8262b7733addc23b9d9189385547d41115' or
            point['f'] != 'rtl/multi_egress/tm_ingress_admission.sv'):
        return None
    capacity = {'small': 16, 'primary': 1024}.get(parameters.get('profile'))
    if capacity is None:
        return None
    line, kind, observation = point.get('l'), point['t'], point['o']
    if line == '52' and kind == 'toggle':
        bit = re.fullmatch(r'(deficit_tree|minimum_tree)\[\d+\]\[(\d+)\]:(?:0->1|1->0)', observation)
        if bit and int(bit[2]) >= capacity.bit_length():
            if bit[1] == 'deficit_tree':
                return ('Each deficit is bounded by its sampled protected minimum and fixed mode stores zero. '
                        f'Every subtree sum is bounded by the contractual sum of protected minima ({capacity} cells).')
            return (f'Each subtree sums a subset of nonnegative configured protected minima, whose legal '
                    f'total is at most {capacity} cells.')
    if ((line == '91' and kind == 'branch' and observation == 'cond_else') or
            (line == '90' and kind == 'expr' and re.fullmatch(
                r'\(\(minimum_tree\[[^\n]+\] <= N_CELL\[\d+:0\]\)==0\) => 0', observation))):
        return f'The root sums all configured protected minima. The legal total is at most {capacity} cells.'
    return None


def review(database, artifact, parameters):
    points = defaultdict(dict)
    with database.open() as stream:
        for line in stream:
            if not line.startswith("C '"):
                continue
            key, count = line[3:].rsplit("' ", 1)
            metadata = coverage_fields(key)
            if in_scope(metadata.get('f', '')) and metadata.get('t') in ('line', 'branch', 'expr', 'toggle'):
                module = Path(metadata['f']).stem
                if key in points[module]:
                    raise ValueError(f'Duplicate coverage point for {module}')
                points[module][key] = int(count)
    if not points:
        raise ValueError('No native coverage points in the production ingress scope')
    unresolved = []
    excluded = []
    summary = {}
    for module, entries in sorted(points.items()):
        adjusted = {}
        module_excluded, module_unresolved = 0, 0
        for key, count in entries.items():
            if count == 0:
                point = coverage_fields(key)
                reason = exclusion(point, parameters)
                if reason:
                    excluded.append({**point, 'reason': reason})
                    module_excluded += 1
                    continue
                unresolved.append(point)
                module_unresolved += 1
            adjusted[key] = count
        summary[module] = {'raw': coverage_totals(entries), 'adjusted': coverage_totals(adjusted),
                           'exclusions': module_excluded, 'unresolved': module_unresolved}
    artifact.write_text(json.dumps({'parameters': parameters, 'module_totals': summary,
                                    'excluded_points': excluded,
                                    'unresolved_points': unresolved}, indent=2) + '\n')
    return len(unresolved)
