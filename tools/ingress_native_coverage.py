"""Report the exact native point population from successful ingress simulations."""

from collections import defaultdict
import json
from pathlib import Path

from memory_tx_native import coverage_fields, coverage_totals


def in_scope(name):
    path = Path(name)
    return 'rtl' in path.parts and path.stem.startswith(('tm_ingress', 'tm_packet_datapath'))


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
    summary = {}
    for module, entries in sorted(points.items()):
        zeros = [coverage_fields(key) for key, count in entries.items() if count == 0]
        unresolved.extend(zeros)
        totals = coverage_totals(entries)
        summary[module] = {'raw': totals, 'adjusted': totals, 'exclusions': 0, 'unresolved': len(zeros)}
    artifact.write_text(json.dumps({'parameters': parameters, 'module_totals': summary,
                                    'unresolved_points': unresolved}, indent=2) + '\n')
    return len(unresolved)
