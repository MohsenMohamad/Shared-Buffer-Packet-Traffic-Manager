"""Print the Phase A eligible mechanical inventory from a frozen RTL checkout."""
from dataclasses import asdict, dataclass
from hashlib import sha256
from pathlib import Path
import json
import re
import sys

M_SEED = '680324539871724905'
ROOT = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path.cwd()

def digest(value):
    return sha256(value.encode('utf-8')).hexdigest()

MODULES = {
    'Resource pools': 'resource_pools reservation_accounting cell_pool descriptor_pool pool_first_free',
    'Descriptor queues': 'queues queue_head_cache queue_links queue_merge',
    'Scheduler': 'scheduler scheduler_core drr_state class_select frame_slots token_bucket',
    'Payload memory and TX': 'memory_tx memory_tx_system memory_tx_pooled payload_banked payload_flat payload_store read_arbiter tx_reader tx_routes tx_serializer tx_slots tx_returns cell_links',
}
BLOCK = {f'tm_{name}': block for block, modules in MODULES.items() for name in modules.split()}
RAM_MODULES = {'tm_payload_banked','tm_payload_flat','tm_payload_store'}
NO_INSTRUMENTATION = {
    'tm_memory_tx_system': {range(51,57)},
}

@dataclass
class Candidate:
    module: str
    line: int
    column: int
    before: str
    after: str
    category: str
    operator: str
    description: str = ''
    consequence: str = ''
    activation: str = ''
    concerns: str = ''
    spec: str = ''
    relation: str = ''

    @property
    def file(self):
        return f'rtl/multi_egress/{self.module}.sv'

    @property
    def block(self):
        return BLOCK[self.module]

    @property
    def key(self):
        return f'{self.file}:{self.line}:{self.column}:{self.operator}:{self.after}'


RULES = (
    ('complement-equality', r'(?<![=!])(?:==|!=)(?!=)', {'==':'!=','!=':'=='}),
    ('change-inclusivity', r'(?<=\s)(?:<=|>=|<|>)(?=\s)', {'<':'<=','<=':'<','>':'>=','>=':'>'}),
    ('exchange-conjunction-disjunction', r'&&|\|\|', {'&&':'||','||':'&&'}),
    ('remove-logical-negation', r'!(?!=)(?=[\w(])', {'!':''}),
    ('complement-single-bit-literal', r"\b1'b[01]\b", {"1'b0":"1'b1","1'b1":"1'b0"}),
    ('reverse-typed-arithmetic', r"(?<=\s)[+-](?=\s+\w+'\()", {'+':'-','-':'+'}),
    ('neighbor-address-bit', r'(?<=\.address\[)0(?=\])', {'0':'1'}),
)

def executable_source(module):
    src = ROOT / f'rtl/multi_egress/{module}.sv'
    in_ports = True
    enabled = True
    comment = False
    for line_number, original in enumerate(src.read_text().splitlines(), 1):
        if in_ports:
            if original == ');':
                in_ports = False
            continue
        if original.startswith('`ifdef') and '_ASSERTIONS' in original:
            enabled = False
            continue
        if not enabled:
            if original.startswith('`endif'):
                enabled = True
            continue
        code = original.partition('//')[0]
        if '/*' in code:
            comment = True
        if comment:
            if '*/' in code:
                comment = False
            continue
        stripped = code.strip()
        if not stripped or re.match(r"^(?:`|parameter\b|localparam\b|input\b|output\b|logic\b|wire\b|typedef\b|import\b|always\b|always_\w+\b|for\b|function\b|end\w*\b|[.]|\(\*)", stripped):
            continue
        if re.search(r'\bfor\s*\(',code) or re.match(r'tm_\w+\s*#\(', stripped):
            continue
        if re.search(r'\b(?:assert|cover|assume)\b', code):
            continue
        if any(line_number in region for region in NO_INSTRUMENTATION.get(module,())):
            continue
        if re.match(r'if\s*\(\s*(?:rank \+|READ_LATENCY\b)', stripped):
            continue
        if not re.search(r"\b(?:assign|if)\b|[<>=?&|!+\-]|\b1'b[01]\b", code):
            continue
        yield line_number, code

def enumerate_mechanics():
    by_module = {}
    for module in BLOCK:
        candidates = []
        for line, code in executable_source(module):
            for operator, pattern, replacements in RULES:
                for match in re.finditer(pattern,code):
                    old = match[0]
                    if operator == 'change-inclusivity' and old == '<=':
                        lead = re.sub(r'^else\s+', '', code[:match.start()].strip())
                        procedural_target = re.search(
                            r'(?:^|[):])\s*(?:\{[^}]+\}|\w+(?:\[[^]]+\]|\.\w+)*)\s*$', lead)
                        depth = lead.count('(') - lead.count(')')
                        if procedural_target and depth == 0 and '=' not in lead:
                            continue
                        if procedural_target and depth == 0 and re.match(r'(?:else\s+)?if\b', lead):
                            continue
                    if operator == 'remove-logical-negation' and re.match(r'rst_n\b',code[match.end():]):
                        continue
                    candidates.append(Candidate(module,line,match.start()+1,old,replacements[old],
                                                'mechanical',operator))
        by_module[module] = sorted(candidates,key=lambda c:digest(f'{M_SEED}|{c.key}'))
    all_candidates = [asdict(candidate) for module in sorted(by_module) for candidate in by_module[module]]
    sys.stdout.write(json.dumps(all_candidates,indent=2,sort_keys=True)+'\n')
    return by_module

def mechanical_order(by_module, block):
    modules = sorted((m for m in BLOCK if BLOCK[m]==block),key=lambda m:digest(f'{M_SEED}|{m}'))
    for i in range(max(map(lambda m:len(by_module[m]),modules))):
        for module in modules:
            if i < len(by_module[module]):
                yield by_module[module][i]


if __name__ == '__main__':
    enumerate_mechanics()
