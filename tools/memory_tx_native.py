"""Native Verilator point parsing and production memory/TX coverage rules."""
from collections import Counter, defaultdict
import gzip
import json
from pathlib import Path
import re

CODE_COVERAGE = ('line', 'branch', 'expr', 'toggle_0_to_1', 'toggle_1_to_0')


def tx_rtl(path):
    source = Path(path)
    return ('/rtl/' in '/' + str(source) and
            source.stem.startswith(('tm_memory_tx', 'tm_payload_', 'tm_cell_links',
                                    'tm_read_arbiter', 'tm_tx_')))


def coverage_fields(key):
    return dict(field.split('\x02', 1) for field in key.split('\x01') if '\x02' in field)


def coverage_disposition(point, parameters):
    module = Path(point['f']).stem
    if (module == 'tm_tx_routes' and parameters.get('latency') == 1 and
            point['t'] == 'line' and point.get('l') == '26'):
        return 'structurally-unreachable', 'No additional route stage exists at L=1.'
    if point['t'] == 'toggle':
        signal = re.sub(r':[01]->[01]$', '', point['o'])
        if signal.endswith('.keep[0]'):
            return 'constant', 'Every complete or partial beat has a valid first byte.'
        if re.fullmatch(r'slot_control\[\d+\]\[\d+\]\.destination\[0\]', signal):
            return 'constant', 'The slot control reports its elaborated bank index.'
        if module == 'tm_tx_serializer' and re.fullmatch(r'(?:offer\.)?destination\[\d+\]', signal):
            return 'constant', 'Each serializer is wired to its elaborated physical egress.'
        if (module in ('tm_memory_tx', 'tm_memory_tx_system', 'tm_memory_tx_pooled') and
                re.fullmatch(r'egress\[\d+\]\.destination\[\d+\]', signal)):
            return 'constant', 'The egress port passes through the serializer fixed physical destination.'
        length_bit = re.search(r'\.length\[(\d+)\]$', signal)
        limit = 192 if parameters.get('profile') == 'small' else 1536
        if length_bit and int(length_bit[1]) >= limit.bit_length():
            return 'contract-constrained', f'Legal bound owners carry at most {limit} bytes.'
        cells = (limit + 63) // 64
        reservation_bit = re.fullmatch(r'reserve_cells\[\d+\]\[(\d+)\]', signal)
        if module == 'tm_memory_tx_pooled' and reservation_bit and int(reservation_bit[1]) >= cells.bit_length():
            return 'contract-constrained', f'Each legal RX reservation represents one frame and holds at most {cells} cells.'
        count_bit = re.search(r'(?:\.cells|\.position|^selected_count)\[(\d+)\]$', signal)
        if count_bit and int(count_bit[1]) >= cells.bit_length():
            return 'contract-constrained', f'Legal frame counts and the one-past-last traversal index are at most {cells}.'
        qid = re.fullmatch(r'(binding|active_owner|next_owner)\[(\d+)\]\.qid\[(\d+)\]|'
                           r'(?:tx_qid|retiring_qid|qid)\[(\d+)\]\[(\d+)\]', signal)
        if qid:
            lane = int(qid[2] or qid[4])
            bit = int(qid[3] or qid[5])
            if bit >= 2 and not (lane & (1 << (bit - 2))):
                return 'contract-constrained', 'The upper queue ID bits encode the physical egress, with zero also allowed for empty owners.'
            if bit >= 2 and qid[1] == 'binding' and parameters.get('stage') in ('B', 'C'):
                return 'constant', 'The production queue binding retains its selected physical egress even when absent.'
        if (module == 'tm_tx_reader' and parameters.get('stage') in ('B', 'C') and
                re.fullmatch(r'binding\.qid\[[23]\]', signal)):
            return 'constant', 'The reader receives the unqualified queue binding whose upper bits are the physical egress.'
        cleanup_bit = re.fullmatch(r'cleanup_released\[(\d+)\]', signal)
        if (module == 'tm_memory_tx_pooled' and parameters.get('stage') == 'C' and
                cleanup_bit and int(cleanup_bit[1]) >= cells.bit_length()):
            return 'contract-constrained', f'One abort completion releases at most its frame reservation of {cells} cells.'
        if (module == 'tm_cell_links' and parameters.get('stage') == 'C' and
                parameters.get('profile') == 'small' and re.fullmatch(r'successors\[15\]\[\d+\]', signal)):
            return 'structurally-unreachable', 'First-free allocation of cell 15 consumes the last physical cell. A nonfinal cell must still have an unmaterialized reservation.'
    return 'unresolved', 'No demonstrated exclusion or applicable production witness.'


def coverage_totals(points):
    counts = {kind: {'hit': 0, 'total': 0} for kind in CODE_COVERAGE}
    for key, value in points.items():
        fields = coverage_fields(key)
        kind = fields['t']
        if kind == 'toggle':
            direction = '0_to_1' if fields['o'].endswith('0->1') else '1_to_0'
            kind = f'toggle_{direction}'
        counts[kind]['total'] += 1
        counts[kind]['hit'] += int(value > 0)
    return counts


def native_points(path):
    opener = gzip.open if path.suffix == '.gz' else open
    counters = {}
    with opener(path, 'rt') as stream:
        for line in stream:
            if not line.startswith("C '"):
                continue
            key, count = line[3:].rsplit("' ", 1)
            fields = coverage_fields(key)
            if tx_rtl(fields.get('f', '')) and fields.get('t') in ('line', 'branch', 'expr', 'toggle'):
                if key in counters:
                    raise ValueError(f'Duplicate native Verilator point in {path}')
                counters[key] = int(count)
    return counters


def rationale(point):
    signal = point['o'].split(':')[0]
    module = Path(point['f']).stem
    if re.match(r'(?:queue|port)_config\[', signal):
        return 'inactive policy configuration'
    if re.search(r'(?:desc|address|first_cell|tx_next|cleanup_next|successors|rank_id|write_id)', signal):
        return 'address, descriptor or link turnover'
    if re.search(r'(?:metadata|tag_value|original_ecn|mark_request|\.keep|\.last)', signal):
        return 'owner metadata or partial beat'
    if re.search(r'(?:\.data|payload|read_data|ram_data|bank_data)', signal):
        return 'payload movement'
    if re.search(r'(?:held|credit|free|\.cells|\.position)', signal):
        return 'resource or traversal range'
    if module == 'tm_tx_slots' or re.search(r'(?:issue|capture|retire|binding|owner|slot|promot)', signal):
        return 'ownership or simultaneous transitions'
    return 'unconfirmed signal context'


def family(point):
    signal = re.sub(r'\[\d+\]', '[]', point['o'].rsplit(':', 1)[0])
    return point['f'], point.get('l', ''), signal


def summarize_families(points):
    groups = defaultdict(list)
    for point in points:
        groups[family(point)].append(point)
    rows = []
    for (source, line, signal), group in groups.items():
        directions = Counter(p['o'].rsplit(':', 1)[-1] for p in group)
        bits = sorted({int(number) for p in group for number in
                       re.findall(r'\[(\d+)\](?=:[01]->[01]$)', p['o'])})
        instances = sorted({p['h'] for p in group if 'h' in p})
        rows.append(dict(source=source, line=line, signal=signal, count=len(group),
                         directions=dict(directions), bits=bits, instances=instances,
                         suspected_cause=rationale(group[0])))
    return sorted(rows, key=lambda row: (-row['count'], row['source'], row['signal']))
