"""Blind stage gates, completeness checks and population-level aggregation."""

import argparse
from collections import Counter, defaultdict
import csv
import hashlib
import json
import os
from pathlib import Path

from proofs import jobs_for
from study import BASE, BLOCKS, COMPLETE, HERE, POPULATION, file_hash, pilot, projection, save, variants


def protocol_digest():
    items = ('PROTOCOL.md', 'study.py', 'suites.py', 'proofs.py', 'control.py', 'queue_legal.sv')
    return hashlib.sha256(b''.join(bytes.fromhex(file_hash(HERE / item)) for item in items)).hexdigest()


def key(record):
    return (record['id'], record['environment'], record['profile'], record['latency'],
            record['boundary'], record.get('formal'))


def expected(row, formal=False):
    if formal:
        return {(row['id'], 'dv', profile, latency, 'formal', job)
                for profile, latency, job in jobs_for(row)}
    return {(row['id'], side, profile, latency, boundary, None)
            for profile, latency, side, boundary in variants(row)}


def read_records(root):
    records = {}
    for path in sorted(root.rglob('*.json')):
        if path.parent.name != 'opaque':
            continue
        row = json.loads(path.read_text())
        index = key(row)
        if index in records:
            raise ValueError('Duplicate measurement identity')
        records[index] = row
    return records


def complete(rows, records, *, baseline=False):
    required = set().union(*(expected(row) for row in rows))
    if baseline:
        required |= set().union(*(expected(row, formal=True) for row in rows))
    accepted = {'PASS'} if baseline else COMPLETE
    missing = required - records.keys()
    invalid = {index for index in required & records.keys() if records[index]['status'] not in accepted}
    return required, missing, invalid


def verified_gate(path, stage):
    gate = json.loads(path.read_text())
    if (gate['stage'] != stage or gate['baseline'] != BASE or gate['population'] != POPULATION
            or gate['protocol_sha256'] != protocol_digest() or not gate['eligible']):
        raise ValueError('Stage gate failed validation')
    return gate


def authorize(args, population, selection):
    if not args.gate:
        raise ValueError('Mutant execution requires an eligible prior-stage gate')
    gate = verified_gate(args.gate, {'pilot':'baseline','simulation':'pilot','formal':'simulation'}[args.action])
    if args.action == 'pilot':
        selected = set().union(*map(set, selection.values()))
    elif args.action == 'simulation':
        selected = {row['id'] for row in population} - set().union(*map(set, selection.values()))
    else:
        selected = set(gate['formal_survivors'])
    rows = [row for row in population if row['id'] in selected]
    if args.shard is not None or args.shards is not None:
        if args.shards is None or args.shard is None or not 0 <= args.shard < args.shards:
            raise ValueError('Invalid shard')
        rows = [row for i, row in enumerate(rows) if i % args.shards == args.shard]
    return rows


def side_status(results):
    applicable = [r for r in results if r['status'] != 'NOT_APPLICABLE']
    if any(r['status'] == 'DETECTED' for r in applicable):
        return 'DETECTED'
    if not applicable:
        return 'NOT_APPLICABLE'
    return 'SURVIVED' if all(r['status'] == 'PASS' for r in applicable) else 'INCOMPLETE'


def rows_for_results(row, records, formal=False):
    return [records.get(index, dict(status='MISSING', id=index[0], environment=index[1],
                                   profile=index[2], latency=index[3], boundary=index[4],
                                   formal=index[5])) for index in sorted(expected(row, formal=formal),
                                                                        key=str)]


def compare(sides, formal):
    a, b = sides
    if a == b == 'DETECTED':
        return 'both'
    if (a, b) == ('DETECTED', 'SURVIVED'):
        return 'designer-only'
    if (a, b) == ('SURVIVED', 'DETECTED'):
        return 'dv-simulation-only'
    if a == b == 'SURVIVED':
        if formal == 'DETECTED':
            return 'formal-only'
        if formal in ('PASS', 'NOT_APPLICABLE'):
            return 'none'
    return 'incomparable'


def aggregate(row, records, with_formal):
    configurations = rows_for_results(row, records)
    designer = [r for r in configurations if r['environment'] == 'designer']
    dv = [r for r in configurations if r['environment'] == 'dv']
    scope = lambda r: (r['profile'], r['latency'], r['boundary'])
    common = {scope(r) for r in designer if r['status'] != 'NOT_APPLICABLE'} & {
        scope(r) for r in dv if r['status'] != 'NOT_APPLICABLE'}
    matched = tuple(side_status([r for r in entries if scope(r) in common]) for entries in (designer, dv))
    full = tuple(side_status(entries) for entries in (designer, dv))
    selected = bool(with_formal and full == ('SURVIVED', 'SURVIVED'))
    formal_records = rows_for_results(row, records, True) if selected else []
    formal_results = {r['status'] for r in formal_records}
    formal = ('NOT_SELECTED' if not selected else 'DETECTED' if 'DETECTED' in formal_results
              else 'INCOMPLETE' if formal_results - {'PASS','NOT_APPLICABLE'}
              else 'PASS' if 'PASS' in formal_results else 'NOT_APPLICABLE')
    if not with_formal:
        formal = 'NOT_APPLICABLE'
    detectors = defaultdict(set)
    categories = defaultdict(set)
    for record in configurations:
        for run in record.get('executions', []):
            if run['status'] == 'DETECTED':
                detectors[record['environment']].add(run['detector_source'])
                categories[record['environment']].add(run['category'])
    return dict(id=row['id'], block=row['block'], designer=full[0], dv_simulation=full[1],
                formal=formal, matched_designer=matched[0], matched_dv_simulation=matched[1],
                matched=compare(matched, 'NOT_APPLICABLE'), full=compare(full, formal),
                formal_selected=selected, simulation_variant_counts=dict(Counter(r['status'] for r in configurations)),
                formal_job_counts=dict(Counter(r['status'] for r in formal_records)),
                censored=sum(run.get('checker') == 'CENSORED' for r in configurations
                             for run in r.get('executions', [])),
                detector_sources={side:sorted(kinds) for side,kinds in detectors.items()},
                detecting_categories={side:sorted(tests) for side,tests in categories.items()})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=('baseline', 'pilot', 'simulation', 'freeze'))
    parser.add_argument('--input', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--root', type=Path, default=HERE.parent.parent)
    args = parser.parse_args()
    records = read_records(args.input)
    population = projection(args.root)
    selection = pilot(population)
    gate = dict(stage=args.stage, baseline=BASE, population=POPULATION, protocol_sha256=protocol_digest(),
                eligible=False, record_count=len(records))
    if args.stage in ('baseline','pilot'):
        if args.stage == 'baseline':
            rows = [dict(id='baseline-' + block, block=block, profiles=[0,1], latencies=[1,2])
                    for block in BLOCKS]
        else:
            ids = set().union(*map(set, selection.values()))
            rows = [row for row in population if row['id'] in ids]
        _, missing, invalid = complete(rows, records, baseline=args.stage == 'baseline')
        gate.update(eligible=not missing and not invalid, missing=sorted(missing,key=str),
                    invalid=sorted(invalid,key=str))
    else:
        final = args.stage == 'freeze'
        rows = [aggregate(row, records, final) for row in population]
        survivors = [row['id'] for row in rows if row['designer'] == row['dv_simulation'] == 'SURVIVED']
        counts = {block: {scope: dict(Counter(row[scope] for row in rows
                    if block == 'total' or row['block'] == block)) for scope in ('matched', 'full')}
                  for block in (*BLOCKS,'total')}
        gate.update(eligible=True, formal_survivors=survivors, totals=counts)
        if final:
            save(args.output / 'frozen-outcomes.json', rows)
            with (args.output / 'frozen-outcomes.csv').open('w', newline='') as stream:
                writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
                writer.writeheader()
                writer.writerows({k:json.dumps(v,sort_keys=True) if isinstance(v,dict) else v
                                  for k,v in row.items()} for row in rows)
            gate['table_sha256'] = file_hash(args.output / 'frozen-outcomes.csv')
            gate['json_sha256'] = file_hash(args.output / 'frozen-outcomes.json')
    save(args.output / 'gate.json', gate)
    if args.stage == 'simulation' and os.environ.get('GITHUB_OUTPUT'):
        matrix = [{'id': item} for item in gate['formal_survivors']]
        with Path(os.environ['GITHUB_OUTPUT']).open('a') as stream:
            stream.write(f'formal_matrix={json.dumps(matrix,separators=(",",":"))}\n')
            stream.write(f'formal_count={len(matrix)}\n')
    print(args.stage, 'eligible' if gate['eligible'] else 'blocked', 'records', len(records),
          'missing', len(gate.get('missing', [])), 'invalid', len(gate.get('invalid', [])))
    return 0 if gate['eligible'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
