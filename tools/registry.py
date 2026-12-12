"""Owned profiles, source sets and executable suite selection."""
import json
from evidence import ROOT


def read(name):
    return json.loads((ROOT / 'verification' / name).read_text())


def sources(name, seen=()):
    isolated = ('multi-egress-scheduler-preparation', 'multi-egress-declarations', 'multi-egress-queues-preparation',
                'multi-egress-queues-compact-preparation', 'multi-egress-memory-tx-preparation')
    if name in seen or name not in (*isolated, 'formal', 'multi-egress-queues-candidate',
                                       'multi-egress-memory-tx-candidate',
                                       'multi-egress-memory-tx-formal',
                                       'multi-egress-scheduler-candidate', 'multi-egress-scheduler-formal'):
        raise ValueError('Unknown or cyclic source set: ' + name)
    data = read('sources/' + name + '.json')
    if name in isolated:
        if 'extends' in data:
            raise ValueError(name + ' must have an isolated source list')
        fixture_dir = {
            'multi-egress-declarations': 'tests/multi_egress',
            'multi-egress-memory-tx-preparation': 'dv/multi_egress_memory_tx',
            'multi-egress-scheduler-preparation': 'dv/multi_egress_scheduler',
        }.get(name, 'dv/multi_egress_queues')
        for filename in data['sources'] + data['headers'] + data['include_dirs']:
            target = (ROOT / filename).resolve()
            allowed = (ROOT / fixture_dir,)
            if name not in ('multi-egress-scheduler-preparation', 'multi-egress-memory-tx-preparation'):
                allowed += (ROOT / 'rtl/include/multi_egress',)
            if not any(target.is_relative_to(directory) for directory in allowed):
                raise ValueError(f'Unexpected {name} input: {filename}')
    inherited = sources(data['extends'], (*seen, name)) if 'extends' in data else dict(
        sources=[], headers=[], include_dirs=[])
    result = {key: list(dict.fromkeys(inherited[key] + data[key]))
              for key in ('sources', 'headers', 'include_dirs')}
    for key, paths in result.items():
        for path in paths:
            target = (ROOT / path).resolve()
            if not target.is_relative_to(ROOT) or not target.exists():
                raise ValueError('Missing or external registered path: ' + path)
            if key != 'include_dirs' and name in ('formal', 'multi-egress-scheduler-formal',
                                                   'multi-egress-memory-tx-formal') and not path.startswith(('rtl/', 'formal/')):
                raise ValueError('Non-production source in formal: ' + path)
    if name in ('formal', 'multi-egress-scheduler-formal', 'multi-egress-memory-tx-formal'):
        from formal_symbols import check_sources
        # No registry-provided exception list: diagnostic fixtures cannot opt in.
        check_sources([ROOT / p for p in result['sources'] + result['headers']],
                      [ROOT / p for p in result['include_dirs']])
    return result
