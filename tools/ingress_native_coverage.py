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
DECISION_RESULT_FIELDS = {
    'rtl/multi_egress/tm_ingress.sv': {'56': 'decision[].result', '67': 'local_decision[].result'},
    'rtl/multi_egress/tm_ingress_admission.sv': {'17': 'decision[].result', '270': 'physical_decision[].result'},
    'rtl/multi_egress/tm_ingress_lane.sv': {'20': 'decision.result'},
    'rtl/multi_egress/tm_packet_datapath.sv': {'31': 'decision[].result'},
    'rtl/multi_egress/tm_packet_datapath_with_store.sv': {'30': 'decision[].result'},
}
PRE_ECN_FIELDS = {
    ('rtl/multi_egress/tm_ingress.sv', '74'): ('final_write[].metadata.mark_request',),
    ('rtl/multi_egress/tm_ingress.sv', '76'): ('final_record.metadata.mark_request', 'publication_q.metadata.mark_request'),
    ('rtl/multi_egress/tm_ingress_lane.sv', '29'): ('final_write.metadata.mark_request',),
}
EGRESS_PORT_FIELDS = {
    ('rtl/multi_egress/tm_packet_datapath.sv', '24'),
    ('rtl/multi_egress/tm_packet_datapath_with_store.sv', '23'),
}
RESERVED_FREE_FIELDS = {
    ('rtl/multi_egress/tm_ingress.sv', '24', 'ingress_candidate_top.dut.datapath.rx'): 'reserved_free',
    ('rtl/multi_egress/tm_packet_datapath.sv', '26', 'ingress_candidate_top.dut.datapath'): 'reserved_free',
    ('rtl/multi_egress/tm_packet_datapath.sv', '58', 'ingress_candidate_top.dut.datapath'): 'pool_reserved_free',
    ('rtl/multi_egress/tm_packet_datapath_with_store.sv', '25', 'ingress_candidate_top.dut'): 'reserved_free',
}
STAGING_ASSERTION_PATHS = {
    '361': (r"\(write_take==1 && \(closed_q != 3'h0\)==0\) => 0",
            'A write take selects an old completed stage head, which requires a nonzero closed count.'),
    '362': (r"\(same_receive_write==1 && \(receiving_closed_q != 3'h0\)==0\) => 0",
            'The proved receive-suffix membership puts the head in a nonempty receive suffix when it is written.'),
    '363': (r'\(abort_mark==1 && \(aborted_unwritten <= closed_after_write\)==0\) => 0',
            'The proved receive suffix lies within the closed ring. An accepted write removes either its head '
            'or an older cell, leaving enough closed entries for the abort invalidation.'),
    '369': (r'\(abort_mark==1 && assembly_write==1\) => 0',
            'Every marked format error sets service_discard, which disables assembly_write on that edge.'),
    '370': (r'\(abort_mark==1 && cleanup_q\[(?:23|47)\]==1\) => 0',
            'The proved cleanup boundary holds new headers and discards old drain beats while cleanup is pending.'),
    '376': (r'\(status_insert==1 && \(status_count_q < STATUS_DEPTH\[3:0\]\)==0 && status_pop==0\) => 0',
            'The proved status FIFO only inserts at full occupancy when the old status also pops.'),
    '378': (r'\(publish_done==1 && cleanup_done==1 && \(publish_slot == cleanup_q\[(?:22:20|46:44)\]\)==1\) => 0',
            'The proved live status generations distinguish pending publication from the cleanup owner.'),
}


def in_scope(name):
    path = Path(name)
    return 'rtl' in path.parts and path.stem.startswith(('tm_ingress', 'tm_packet_datapath'))


def composed_wiring_exclusion(point, ports):
    file, line, observation = point['f'], point.get('l'), point['o']
    hierarchy = point.get('h', '')
    rx = 'ingress_candidate_top.dut.datapath.rx'
    if file == 'rtl/multi_egress/tm_ingress_lane.sv' and point['t'] == 'toggle':
        lane = re.fullmatch(re.escape(rx) + r'\.g_ingress\[(\d+)\]\.lane', hierarchy)
        if lane and int(lane[1]) < ports:
            field = re.fullmatch(r'decision\.ingress\[(\d+)\]:(?:0->1|1->0)', observation)
            if line == '20' and field:
                lane_index, bit_index = int(lane[1]), int(field[1])
                if bit_index < (ports - 1).bit_length() and not (lane_index & (1 << bit_index)):
                    return 'The lane receives the decision routed to its own physical ingress or the zero default.'
            if line == '107' and observation == 'expected_keep[0]:1->0':
                return 'The expected mask is all ones or all ones shifted right by at most seven. Bit zero never falls.'
    if file != 'rtl/multi_egress/tm_ingress.sv' or point['t'] != 'expr' or hierarchy != rx:
        return None
    cell_width = 10 if ports == 4 else 4
    append_enable = f'committed_append[{2 * cell_width}]'
    write_enable = f'committed_write[{512 + cell_width}]'
    write_address = f'committed_write[{511 + cell_width}:512]'
    append_successor = f'committed_append[{cell_width - 1}:0]'
    lookup_enable = f'cleanup_lookup[{cell_width}]'
    lookup_address = f'cleanup_lookup[{cell_width - 1}:0]'
    if line == '231' and observation in {
        f'({append_enable}==1 && ({write_address} == {append_successor})==0) => 0',
        f'({append_enable}==1 && {write_enable}==0) => 0',
    }:
        return 'The committed-write block enables an append only with the accepted write and uses that write address as successor.'
    if line == '235' and observation in {
        f'({lookup_enable}==1 && ({lookup_address} == cleanup_cell)==0) => 0',
        f'({lookup_enable}==1 && cleanup_done==1) => 0',
        f'({lookup_enable}==1 && cleanup_has_cell==0) => 0',
    }:
        return 'The cleanup block enables lookup only at a grant with more than one remaining cell and drives the returned cell address.'
    if line == '241':
        publication = 'publication[70]' if ports == 4 else 'publication[51]'
        signals = {append_enable, write_enable, publication, 'cleanup_present', 'write_offer'}
        signals.update(f'{signal}[{p}]' for signal in ('ingress_ready', 'reserve_commit') for p in range(ports))
        if observation in {f'({signal}==1) => 0' for signal in signals}:
            return 'Inactive ingress disables capture, admission service, write and cleanup grants, and publication.'
    return None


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
            if port < ports and bit_index < (ports - 1).bit_length():
                if not port & (1 << bit_index):
                    return f'This bit of the physical decision ingress field is tied to zero for elaborated port {port}.'
                if direction == '1->0':
                    return f'This constant bit of elaborated ingress {port} may rise at native initialization and never falls.'
    return None


def stage_service_exclusion(point, ports, latency):
    if latency not in (1, 2):
        return None
    rx = 'ingress_candidate_top.dut.datapath.rx'
    file = point['f']
    kind, observation = point['t'], point['o']
    suffix = '_M2' if latency == 2 else ''
    module = file.removeprefix('rtl/multi_egress/').removesuffix('.sv')
    if point.get('page') != f'v_{kind}/{module}__P{int(ports == 2)}{suffix}':
        return None
    site = point.get('l'), point.get('n')
    hierarchy = point.get('h')
    stage_maximum = 2 if ports == 2 else 3
    stage = f'The proved staged-entry maximum is {stage_maximum}, below the four-entry hardware capacity.'
    room = f'{stage} A native initialization rise remains possible, and the derived stage-room bit never falls.'
    candidate_room = rf'candidate\[[0-{ports - 1}]\]\.stage_room:1->0'
    free_width, candidate_index = (5, 6) if ports == 2 else (11, 7)
    if file == 'rtl/multi_egress/tm_ingress.sv' and hierarchy == rx:
        if kind == 'expr' and site == ('228', '59') and observation in (
                f"(write_offer==1 && (free_cells != {free_width}'h0)==0) => 0", '(write_offer==1 && write_accept==0) => 0'):
            return ('Physical ownership and staged-credit conservation prove that an old staged offer has '
                    'reserved credit and a physical free address, so the selected write is accepted.')
        if kind == 'toggle' and site == ('66', '35') and re.fullmatch(candidate_room, observation):
            return room
    if file == 'rtl/multi_egress/tm_ingress_admission.sv' and hierarchy == f'{rx}.admission':
        if kind == 'toggle' and site == ('16', '41') and re.fullmatch(candidate_room, observation):
            return room
        if (kind == 'expr' and site == ('220', '21') and
                re.fullmatch(rf"\(candidate\[\(32'h35 \* 32'sh([0-{ports - 1}])\)\[{candidate_index}:0\]\+:53\]\[50\]==0 && "
                             rf"candidate\[\(32'h35 \* 32'sh\1\)\[{candidate_index}:0\]\+:53\]\[51\]==0\) => 0", observation)):
            return f'{stage} The admission candidate always has stage room.'
    if file != 'rtl/multi_egress/tm_ingress_lane.sv' or hierarchy not in {f'{rx}.g_ingress[{p}].lane' for p in range(ports)}:
        return None
    disposition = 'The proved small disposition population is at most six, below the eight-entry hardware capacity.'
    if kind == 'expr':
        if (ports == 2 and site == ('137', '32') and
                observation == '((status_count_q < STATUS_DEPTH[3:0])==0 && status_pop==0) => 0'):
            return disposition
        if ((site == ('139', '62') and observation == '((stage_used < STAGE_DEPTH[2:0])==0 && write_take==0) => 0') or
                (site == ('156', '58') and observation == '(bad_format==0 && (word_q != 3\'h0)==0 && candidate[50]==0) => 0')):
            return stage
    if kind == 'toggle':
        if site == ('17', '31') and observation == 'candidate.stage_room:1->0':
            return room
        fields = {
            ('76', '19'): ('closed_q', '[2]', stage),
            ('76', '29'): ('stage_used', '[2]', stage),
            ('81', '19'): ('receiving_closed_q', '[12]', 'The proved service budget leaves at most one closed cell of the receiving generation.'),
            ('102', '19'): ('closed_after_write', '[12]' if ports == 2 else '[2]',
                            f'The proved service transition leaves at most {ports // 2} closed cells after the write take.'),
            ('102', '39'): ('receiving_after_write', '[12]', 'The proved receiving suffix leaves at most one cell after the write take.'),
            ('103', '19'): ('invalidated_closed', '[12]', 'The proved receiving suffix invalidates at most one closed cell.'),
            ('103', '39'): ('aborted_unwritten', '[12]', 'The proved receiving suffix discards at most one unwritten closed cell.'),
        }
        if ports == 2:
            fields['92', '20'] = ('status_count_q', '[3]', disposition)
        field = fields.get(site)
        if field and re.fullmatch(rf'{field[0]}\[{field[1]}\]:(?:0->1|1->0)', observation):
            return field[2]
    return None


def exclusion(point, parameters, reached_rotation_branches=()):
    """Apply reviewed elaboration and contract bounds to exact production points."""
    if parameters.get('production_revision') != '93aa7e8262b7733addc23b9d9189385547d41115':
        return None
    capacity = {'small': 16, 'primary': 1024}.get(parameters.get('profile'))
    if capacity is None:
        return None
    ports, max_frame_cells = (2, 3) if capacity == 16 else (4, 24)
    stage_reason = stage_service_exclusion(point, ports, parameters.get('latency'))
    if stage_reason:
        return stage_reason
    line, kind, observation = point.get('l'), point['t'], point['o']
    if (kind == 'toggle' and (point['f'], line, point.get('h')) ==
            ('rtl/multi_egress/tm_ingress.sv', '76', 'ingress_candidate_top.dut.datapath.rx') and
            observation == 'publication_q.present:1->0'):
        return ('The retained record loads only when final_record.present is one. The register holds otherwise; '
                'local reset clears publication_valid_q without writing this retained field.')
    if kind == 'expr' and (point['f'], point.get('h')) == (
            'rtl/multi_egress/tm_ingress.sv', 'ingress_candidate_top.dut.datapath.rx'):
        if (line, point.get('n')) == ('110', '33'):
            profile = 1 if ports == 2 else 0
            latency_suffix = '_M2' if parameters.get('latency') == 2 else ''
            module = f'tm_ingress__P{profile}{latency_suffix}'
            if (point.get('page') == f'v_expr/{module}' and f'v_branch/{module}' in reached_rotation_branches and
                    observation == f'(winner[{ports.bit_length() - 1}]==0 && eligible[port+:1]==1) => 1'):
                return ('Verilator 5.054 elaborates this probe after updating winner.present. The same-instance '
                        'true branch counts the original condition before the update and has a checked hit.')
        rank_check = (line, point.get('n')) == ('217', '84')
        if rank_check and observation == '((ranks < N_RX)==0) => 0':
            return 'At lane j the loop has counted at most j earlier commits, and j is less than N_RX.'
        desc_width, slice_index = (3, 2) if ports == 2 else (8, 4)
        if rank_check and observation == (
                f"((grant_desc[(32'h{desc_width} * lane)[{slice_index}:0]+:{desc_width}] == "
                f"rank_id[(32'h{desc_width} * ranks)[{slice_index}:0]+:{desc_width}])==0) => 0"):
            return ('The composed descriptor event proof in run 52555038463 checks the exact grant ID '
                    'from the rank indexed by the preceding commits at both latencies.')
        if ((line, point.get('n')) == ('227', '70') and
                observation in ('((cells <= unreserved)==0) => 0', '((ranks <= free_desc)==0) => 0')):
            return ('The resolved admission proof in run 52501628158 bounds the physical commit batch '
                    'by the presented old cell and descriptor credit fields in both admission modes.')
        if ports == 2 and rank_check and observation == '(rank_valid[ranks[0]+:1]==0) => 0':
            return ('Small descriptor composition in run 52768099201 proves old bitmap population. '
                    'Every earlier-rank index used by a commit is within that old population.')
        if ports == 2 and (line, point.get('n')) == ('220', '80') and observation == (
                "(reserve_commit[prior[0]+:1]==1 && "
                "(grant_desc[(32'h3 * prior)[2:0]+:3] != grant_desc[(32'h3 * lane)[2:0]+:3])==0) => 0"):
            return ('Small descriptor composition in run 52768099201 proves distinct committed old-free ranks '
                    'and the physical event map matches those ranks to the actual grants.')
        if ports == 4 and rank_check and observation == '(rank_valid[ranks[1:0]+:1]==0) => 0':
            return ('Primary descriptor composition in run 52956260537 establishes exact old population. '
                    'The committed batch fits that count, so every consumed old rank is valid.')
        if ports == 4 and (line, point.get('n')) == ('220', '80') and observation == (
                "(reserve_commit[prior[1:0]+:1]==1 && "
                "(grant_desc[(32'h8 * prior)[4:0]+:8] != grant_desc[(32'h8 * lane)[4:0]+:8])==0) => 0"):
            return ('Primary descriptor composition in run 52956260537 proves distinct old-free committed '
                    'ranks. The physical event map identifies the matching actual grants.')
        if (line, point.get('n')) == ('237', '58') and observation == (
                f"(cleanup_done==1 && (cleanup_released != {capacity.bit_length()}'h0)==0) => 0"):
            return ('The reservation-record proof in run 52770404908 matches terminal cleanup to the '
                    'positive original held reservation at both latencies in both profiles.')
    reserved_bound = ports * (max_frame_cells + 4)
    credit_proofs = ('run 52454937103' if capacity == 16 else 'runs 52454937103 and 52499848566')
    field = RESERVED_FREE_FIELDS.get((point['f'], line, point.get('h')))
    if kind == 'toggle' and field:
        bit = re.fullmatch(rf'{field}\[(\d+)\]:(?:0->1|1->0)', observation)
        if bit and reserved_bound.bit_length() <= int(bit[1]) < capacity.bit_length():
            return (f'The reserved-credit proofs in {credit_proofs} bound the pool and public reserved-free '
                    f'counts to {reserved_bound} at both latencies. This is an exact copy or zero.')
    if (kind == 'expr' and point['f'] == 'rtl/multi_egress/tm_ingress.sv' and line == '228' and
            point.get('h') == 'ingress_candidate_top.dut.datapath.rx' and
            observation == f"(write_offer==1 && (reserved_free != {capacity.bit_length()}'h0)==0) => 0"):
        return (f'The reserved-credit proofs in {credit_proofs} establish nonzero reserved credit for '
                'every staged write offer at both latencies.')
    wiring_reason = composed_wiring_exclusion(point, ports)
    if wiring_reason:
        return wiring_reason
    if kind == 'expr' and point['f'] == 'rtl/multi_egress/tm_ingress_lane.sv':
        if ((line, point.get('n')) == ('368', '56') and
                observation == '(service_pop==1 && (head[123] == service_first_q)==0) => 0' and
                point.get('h') in {f'ingress_candidate_top.dut.datapath.rx.g_ingress[{lane}].lane'
                                   for lane in range(ports)}):
            return ('The capture FIFO proof in run 52825731474 ties the serviced old head framing '
                    'to the lane service phase at both latencies.')
        if (line, point.get('n')) == ('373', '68') and point.get('h') in {
                f'ingress_candidate_top.dut.datapath.rx.g_ingress[{lane}].lane' for lane in range(ports)}:
            prefix_checks = ('(chain_q[4:0] == staged_head[5:1])==0',
                             '(chain_q[15:13] == staged_head[8:6])==0', 'chain_q[16]==0') if ports == 2 else (
                             '(chain_q[10:0] == staged_head[11:1])==0',
                             '(chain_q[33:31] == staged_head[14:12])==0', 'chain_q[34]==0')
            if any(observation == f'(write_take==1 && link_needed==1 && {term}) => 0' for term in prefix_checks):
                return ('The staged-chain proof in run 52822623185 ties each accepted noninitial write '
                        'to an open prefix with the same live slot and exact next ordinal.')
        rule = STAGING_ASSERTION_PATHS.get(line)
        if rule and re.fullmatch(rule[0], observation):
            return rule[1]
        if line == '371' and re.fullmatch(
                r"\(cleanup_done==1 && (?:cleanup_take==0|cleanup_q\[(?:23|47)\]==0|"
                r"\(cleanup_q\[(?:4:0|10:0)\] <= (?:5|11)'h1\)==0)\) => 0", observation):
            return 'The local completion input comes from a grant to a pending context with at most one cell left.'
    if kind == 'toggle':
        if (point['f'], line) in EGRESS_PORT_FIELDS:
            entry = re.fullmatch(r'egress\[(\d+)\]\.destination\[(\d+)\]:(0->1|1->0)', observation)
            if entry:
                lane, bit = int(entry[1]), int(entry[2])
                if lane < ports and (not lane & (1 << bit) or entry[3] == '1->0'):
                    return (f'The serializer destination is the elaborated egress lane {lane} on every edge. '
                            'Native initialization may raise a constant-one bit once, and it never falls.')
            first_byte = re.fullmatch(r'egress\[(\d+)\]\.beat\.keep\[0\]:1->0', observation)
            if first_byte and int(first_byte[1]) < ports:
                return ('Keep mask bit zero is set for a full beat or any positive partial tail. '
                        'Native initialization can raise it once and it never falls.')
        if (point['f'], line) == ('rtl/multi_egress/tm_ingress.sv', '67'):
            entry = re.fullmatch(r'local_decision\[(\d+)\]\.ingress\[(\d+)\]:(?:0->1|1->0)', observation)
            if entry:
                port, bit = map(int, entry.groups())
                if port < ports and bit < (ports - 1).bit_length() and not port & (1 << bit):
                    return f'The physical lane {port} receives a matching ingress ID or an absent all-zero decision.'
        raw_signal, _, direction = observation.rpartition(':')
        if direction in ('0->1', '1->0'):
            signal = re.sub(r'\[\d+\]', '[]', raw_signal)
            if signal in PRE_ECN_FIELDS.get((point['f'], line), ()):
                return 'The final record leaves the mark at its zero default until the separate publication ECN sample.'
            result = DECISION_RESULT_FIELDS.get(point['f'], {}).get(line)
            if result and signal == result + '[]' and raw_signal.endswith('[1]'):
                return 'RX_GRANT and RX_REJECT use encodings 0 and 1. The decision copies leave bit 1 at zero.'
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
    if kind == 'expr' and line in ('151', '167'):
        empty = r"\(\(\(32'sh0 & \(32'sh1 << peer\)\) != 32'sh0\)==1 && \(header\[[^\n]+\] == header\[[^\n]+\]\)==1\) => 1"
        all_peers = (1 << ports) - 1
        if re.fullmatch(empty, observation):
            return 'The elaborated empty mask never includes a peer, regardless of queue equality.'
        if observation == f"(((32'sh{all_peers:x} & (32'sh1 << peer)) != 32'sh0)==0) => 0":
            return f'The elaborated mask selects all {ports} peers, so every loop index belongs to it.'
        if line == '167':
            pair_prefix = r"\(\(\(32'sh([0-9a-f]+) & \(32'sh1 << peer\)\) != 32'sh0\)"
            no_peer = re.fullmatch(pair_prefix + r'==0\) => 0', observation)
            if no_peer:
                mask = int(no_peer[1], 16)
                if mask <= all_peers and mask & (mask + 1) == 0:
                    return 'The pair loop visits only earlier ports of a selected port. Every earlier port belongs to this low prefix.'
            matching_peer = re.fullmatch(pair_prefix + r'==1 && \(header\[[^\n]+\] == header\[[^\n]+\]\)==1\) => 1', observation)
            if matching_peer:
                mask = int(matching_peer[1], 16)
                if mask <= all_peers and mask.bit_count() == 1:
                    return 'The only selected port cannot have an earlier peer in the same one-port mask.'
    if kind == 'expr' and line == '171' and re.fullmatch(
            r"\(\(header\[[^\n]+\] >= used_on_queue\[[^\n]+\]\[\(32'h[0-9a-f]+ \* 32'sh0\)\[\d+:0\]\+:\d+\]\)==[01]\) => [01]",
            observation):
        return 'The empty mask selects no queue to enter the protection accumulation branch.'
    if kind == 'toggle':
        reason = admission_toggle_exclusion(line, observation, ports, max_frame_cells)
        if reason:
            return reason
        if line == '181':
            entry = re.fullmatch(r'g_classify\[(\d+)\]\.allowance\[(\d+)\]:(?:0->1|1->0)', observation)
            shared_width_max = (1 << capacity.bit_length()) - 1
            bound = shared_width_max * 4096
            if entry and int(entry[1]) < ports and int(entry[2]) >= bound.bit_length():
                return (f'Old shared credit is an unsigned cell count of at most {shared_width_max} by width. '
                        f'The legal alpha cap of 4096 bounds allowance by {bound}.')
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
                # A hypothetical mask includes the current header and may
                # include every earlier demand even if the actual batch rejects.
                demand_bound = (earlier.bit_count() + 1) * max_frame_cells
                shared_product_bound = 4096 * demand_bound
                # Each profile has the integer U + sum(H) invariant.
                sum_bound = capacity + demand_bound
                if signal == 'used_alpha':
                    bound = shared_product_bound
                    basis = f'At most {demand_bound} cells in this mask can consume shared credit. The legal alpha cap is 4096.'
                else:
                    bound = (sum_bound << 8) + shared_product_bound if signal == 'threshold_cost' else sum_bound
                    ownership_run = 52822623185 if ports == 2 else 52956260537
                    basis = (f'Composed integer conservation bounds old held credit to {capacity} cells '
                             f'(ownership run {ownership_run}). Validated demand for this mask '
                             f'is at most {demand_bound} cells. The legal alpha cap is 4096.')
                if int(bit_index) >= bound.bit_length():
                    return f'{basis} The widened arithmetic bounds {signal} by {bound}.'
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
    reached_rotation_branches = set()
    for key, count in read_database(database).items():
        metadata = coverage_fields(key)
        if in_scope(metadata.get('f', '')) and metadata.get('t') in ('line', 'branch', 'expr', 'toggle'):
            points[Path(metadata['f']).stem][key] = count
        if count and (
                metadata.get('f'), metadata.get('l'), metadata.get('n'), metadata.get('t'),
                metadata.get('o'), metadata.get('h')) == (
                    'rtl/multi_egress/tm_ingress.sv', '110', '13', 'branch', 'if',
                    'ingress_candidate_top.dut.datapath.rx'):
            reached_rotation_branches.add(metadata.get('page'))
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
            reason = exclusion(point, parameters, reached_rotation_branches if count == 0 else ())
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


def read_archive(directory, parameters, workload):
    from multi_egress_ingress import cases, REGISTRY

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
    args = SimpleNamespace(workload=workload, seed=None, directed=False,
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


def merge_archives(baseline, extension, output, parameters, pressure=None, witnesses=None, threshold=None, stage=None,
                   reserved=None, controls=None):
    from multi_egress_ingress import (NATIVE_CONFIGURATION, NATIVE_CONTROL_DIRECTIONS, NATIVE_CREDIT_PRESSURE, NATIVE_DIRECTED,
                                     NATIVE_RESERVED_BOUNDARY, NATIVE_STAGE_PRESSURE, NATIVE_THRESHOLD)

    inputs = [(baseline, None), (extension, NATIVE_CONFIGURATION)]
    if pressure:
        inputs.append((pressure, NATIVE_CREDIT_PRESSURE))
    if witnesses:
        inputs.append((witnesses, NATIVE_DIRECTED))
    if threshold:
        inputs.append((threshold, NATIVE_THRESHOLD))
    if stage:
        inputs.append((stage, NATIVE_STAGE_PRESSURE))
    if reserved:
        inputs.append((reserved, NATIVE_RESERVED_BOUNDARY))
    if controls:
        inputs.append((controls, NATIVE_CONTROL_DIRECTIONS))
    sources, observations = zip(*(read_archive(directory, parameters, workload) for directory, workload in inputs))
    original = observations[0]
    if (len({row['run'] for row in sources}) != len(sources) or not original or
            any(points.keys() != original.keys() for points in observations[1:])):
        raise ValueError('Native archives have duplicate runs or different point populations')
    merged = {key: sum(points[key] for points in observations) for key in original}
    output.mkdir(parents=True)
    database = output / 'combined.dat'
    with database.open('w') as stream:
        stream.write('# SystemC::Coverage-3\n')
        for key, count in merged.items():
            stream.write(f"C '{key}' {count}\n")
    missing = review(database, output / 'points.json', parameters)
    (output / 'merge-summary.json').write_text(json.dumps({
        'sources': sources, 'parameters': parameters, 'point_population': len(original),
        'changed_point_population': 0, 'lost_hits': 0,
        'new_hits': sum(count == 0 and merged[key] > 0 for key, count in original.items()),
        'unexplained_points': missing, 'native_coverage': 'FAIL' if missing else 'PASS',
    }, indent=2) + '\n')
    print(f'Native archive merged for {parameters["profile"]}/L={parameters["latency"]}: {missing} unexplained points')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Merge two checked native ingress archives')
    parser.add_argument('--baseline', type=Path, required=True)
    parser.add_argument('--extension', type=Path, required=True)
    parser.add_argument('--pressure', type=Path)
    parser.add_argument('--witnesses', type=Path)
    parser.add_argument('--threshold', type=Path)
    parser.add_argument('--stage', type=Path)
    parser.add_argument('--reserved', type=Path)
    parser.add_argument('--controls', type=Path)
    parser.add_argument('--profile', choices=('small', 'primary'), required=True)
    parser.add_argument('--latency', type=int, choices=(1, 2), required=True)
    parser.add_argument('--rtl', required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    merge_archives(args.baseline, args.extension, args.output, {
        'profile': args.profile, 'latency': args.latency, 'boundary': 'store', 'production_revision': args.rtl,
    }, pressure=args.pressure, witnesses=args.witnesses, threshold=args.threshold, stage=args.stage,
       reserved=args.reserved, controls=args.controls)
