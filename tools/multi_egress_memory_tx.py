"""Launch independent memory/TX preparation and exact-source candidate cases."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import json
import os
from pathlib import Path
import random
import resource
import re
import shutil
import subprocess
import sys
from uuid import uuid4

from evidence import Case, IGNORED, ROOT, Run, completed, output, sha
from formal_solver import DEFAULT_SOLVER, smtbmc_engine, verify_solver
from hdl_dependencies import GitInputs, WorktreeInputs
from memory_tx_identity import (MERGED_SOURCE_REGISTRY, build_inputs, registered_merge,
                                verify_merged_checkout)
from memory_tx_native import coverage_disposition, coverage_fields, coverage_totals, native_points, tx_rtl
from memory_tx_mutations import DETECTORS, OWNERSHIP_PLANTS, create as create_plants
from registry import read, sources

PREPARATION = 'multi-egress-memory-tx-preparation'
CANDIDATE = 'multi-egress-memory-tx-candidate'
FORMAL = 'multi-egress-memory-tx-formal'
SUITES = 'multi-egress-memory-tx/suites.json'
WORKLOADS = ('mixed', 'saturated', 'single_egress', 'sparse', 'reset')
SEEDS = (17, 31, 53, 71, 97, 131, 193, 257)
CANDIDATE_SEEDS = (*SEEDS, 263, 269, 277, 281, 293, 307, 317, 331, 347, 359, 373, 389)
FORMAL_PLANTS = {'route-late': 'a_route', 'physical-slot': 'a_physical_enables',
                 'issue-full': 'a_credit', 'offer-late': 'a_presentation',
                 'stalled-return': 'a_return', 'early-descriptor': 'a_return',
                 'ownership-conservation': 'a_cell_conservation', 'ownership-order': 'a_issue_order'}
PROFILES = {'primary': 0, 'small': 1}
TOOL_INPUTS = ('Makefile', 'tools/run.py', 'tools/registry.py', 'tools/evidence.py',
               'tools/failure_capture.py', 'tools/multi_egress_memory_tx.py', 'tools/memory_tx_native.py',
               'tools/memory_tx_identity.py', 'tools/hdl_dependencies.py', MERGED_SOURCE_REGISTRY,
               'tools/dependencies.json', 'tools/packages.lock.json')
CONTRACTS = ('docs/implementation/memory-tx-boundary.md', 'docs/spec/payload-memory.md',
             'docs/spec/multi-egress-traffic-manager.md', 'docs/spec/multi-egress-interfaces.md',
             'docs/spec/verification.md', 'docs/spec/formal.md', 'docs/spec/reset-timing.md',
             'verification/requirements.json')


def checked_toolchain(installation):
    activation = installation / '.tools/environment.json'
    if activation.is_file():
        os.environ.update(json.loads(activation.read_text()))
    stamp = json.loads((installation / '.tools/setup.json').read_text())
    uvm = (installation / '.deps/src/uvm').resolve()
    if Path(os.environ.get('UVM_HOME', '')).resolve() != uvm:
        raise ValueError('Use UVM_HOME from the selected installation')
    if stamp['sources'] != json.loads((ROOT / 'tools/dependencies.json').read_text()):
        raise ValueError('Toolchain sources differ from the lock')
    if stamp['packages'] != json.loads((ROOT / 'tools/packages.lock.json').read_text())['packages']:
        raise ValueError('Toolchain packages differ from the lock')
    if not stamp['uvm_digests'] or any(
            not name.startswith('.deps/src/uvm/') or sha(installation / name) != digest
            for name, digest in stamp['uvm_digests'].items()):
        raise ValueError('UVM input differs from the lock')
    verilator = shutil.which('verilator')
    if not verilator or not Path(verilator).resolve().is_relative_to(installation / '.tools/install'):
        raise ValueError('Use Verilator from the selected installation')
    return uvm / 'src'


def case(run, name):
    result = Case(run, name)
    result.data['source_capture_paths'] = run.provenance['source_identity_paths']
    return result


def code_coverage_configuration(build, registered, uvm=None):
    config = build.path / 'production-code.vlt'
    excluded = [path for path in registered['sources'] if path.startswith('rtl/') and not tx_rtl(path)]
    if uvm is not None:
        excluded.append(f'{uvm}/*')
    config.write_text('`verilator_config\n' +
                      ''.join(f'coverage_off -file "*{path}"\n' for path in excluded))
    build.data['artifacts']['coverage_configuration'] = str(config)
    build.data['coverage_configuration_sha256'] = sha(config)
    return [str(config), '--coverage-line', '--coverage-branch', '--coverage-expr',
            '--coverage-toggle', '--coverage-max-width', '512']


def simulate(run, args, executable, name, parameters, marker, switches=(), keep_trace=False,
             coverage_class='qualification'):
    sim = case(run, name)
    sim.data['coverage_class'] = coverage_class
    trace = sim.path / 'observed.hex'
    vector = sim.path / 'bins.txt'
    native = sim.path / 'coverage.dat'
    commits = sim.path / 'physical-commits.hex'
    sim.data['artifacts'].update(sampled_edge_stream=str(trace),
                                 coverage_vector=str(vector), simulator_coverage=str(native))
    if args.action == CANDIDATE:
        sim.data['artifacts']['physical_commits'] = str(commits)
        switches = (*switches, f'+TX_COMMITS={commits}')
    sim.data['parameters'] = parameters
    step = sim.execute([str(executable), '+UVM_NO_RELNOTES', f'+TX_TRACE={trace}',
                        f'+TX_BINS={vector}', f'+verilator+coverage+file+{native}', *switches],
                       timeout=args.timeout, cwd=sim.path, stem='simulation')
    result = completed(step, marker)
    if name == 'sv-coverage-closure':
        for line in output(step).splitlines():
            if line.startswith('TX_CLOSURE '):
                print(line, flush=True)
    if args.action == CANDIDATE and result[0] == 'FAIL':
        diagnostic = [line for line in output(step).splitlines() if line.startswith('TX_REPRO ')]
        if diagnostic:
            public = sim.path / 'public-reproducer.json'
            public.write_text(json.dumps({
                'rtl_revision': run.provenance['candidate_revision'],
                'dv_revision': run.provenance['dv_revision'],
                'effective_tree': run.provenance['effective_tree'],
                'selection': parameters,
                'command': ['make', CANDIDATE, f'RUN_ARGS=--profile {parameters["profile"]} '
                            f'--latency {parameters["latency"]} --stage {parameters["stage"]} '
                            f'--candidate-revision {run.provenance["candidate_revision"]}'],
                'simulation_argv': step['argv'],
                'edge_record': diagnostic,
            }, indent=2) + '\n')
            sim.data['artifacts']['public_reproducer'] = str(public)
    if args.action == CANDIDATE and result[0] == 'PASS':
        for artifact in ('physical_commits', 'sampled_edge_stream', 'simulator_coverage'):
            raw = Path(sim.data['artifacts'][artifact])
            if artifact == 'simulator_coverage' and coverage_class == 'legal':
                continue
            if raw.is_file() and (artifact != 'sampled_edge_stream' or not keep_trace):
                compressed = raw.with_suffix(raw.suffix + '.gz')
                with raw.open('rb') as source, gzip.open(compressed, 'wb', compresslevel=1) as dest:
                    shutil.copyfileobj(source, dest)
                raw.unlink()
                sim.data['artifacts'][artifact] = str(compressed)
    passed = sim.finish(*result)
    return (trace, vector) if passed else None


def scenario(run, args, executable, parameters, workload, seed, name=None, switches=(),
             marker='MEMORY_TX_SCENARIO_PASS', coverage_class='legal'):
    selection = (f'+UVM_TESTNAME=memory_tx_{workload}_test',
                 f'+verilator+seed+{seed}', f'+TX_SEED={seed}') if workload else ()
    return simulate(run, args, executable, name or f'{workload}-{seed}',
                    dict(parameters, workload=workload or 'directed', seed=seed), marker,
                    (*selection, *switches), keep_trace=name is None and seed == 17,
                    coverage_class=coverage_class)


def execute_suite(run, args, executable, parameters):
    if args.service_only:
        service_suite(run, args, executable, parameters)
        return
    if args.workload:
        scenario(run, args, executable, parameters, args.workload, args.seed)
        return
    capability = simulate(run, args, executable, 'native-randomization', parameters,
                          'MEMORY_TX_RANDOM_CAPABILITY_PASS',
                          ('+TX_CAPABILITY', '+verilator+seed+17'))
    if parameters.get('stage') == 'C':
        for seed in (17, 31, 53):
            scenario(run, args, executable, parameters, None, seed, f'pooled-{seed}',
                     (f'+verilator+seed+{seed}', f'+TX_SEED={seed}',
                      *(('+TX_NATIVE_TARGETS',) if seed == 17 else ())))
        for witness in ('range', 'ordering', 'reset-successor'):
            scenario(run, args, executable, parameters, None, 17, f'pooled-native-{witness}',
                     ('+verilator+seed+17', '+TX_SEED=17', f'+TX_NATIVE_CLOSURE={witness}'))
        return
    directed = scenario(run, args, executable, parameters, None, 0, 'directed',
                        coverage_class='detector-qualification')
    if args.action == CANDIDATE:
        scenario(run, args, executable, parameters, None, 0, 'directed-legal',
                 ('+TX_LEGAL_DIRECTED', '+TX_NATIVE_TARGETS', '+TX_NATIVE_CLOSURE'))
    if args.smoke or capability is None:
        return
    if args.action == CANDIDATE:
        scenario(run, args, executable, parameters, None, 0, 'length-sweep', ('+TX_LENGTH_SWEEP',))
        if parameters['stage'] == 'B':
            scenario(run, args, executable, parameters, 'mixed', 401, 'composed-stress',
                     ('+TX_COMPOSED_STRESS',))
            if parameters['profile'] == 'primary':
                service_suite(run, args, executable, parameters)

    seeds = CANDIDATE_SEEDS if args.action == CANDIDATE else SEEDS
    cases = [(workload, seed) for workload in WORKLOADS for seed in seeds]
    outcomes = {}
    with ThreadPoolExecutor(max_workers=args.jobs) as executor:
        for (workload, seed), result in zip(cases, executor.map(
                lambda item: scenario(run, args, executable, parameters, *item), cases)):
            outcomes[(workload, seed)] = result

    for workload in WORKLOADS:
        baseline = outcomes[(workload, 17)]
        if baseline is None:
            case(run, f'{workload}-17-replay').finish('NOT_RUN', 'Cold baseline did not complete')
            continue
        switches = [f'+TX_REPLAY={baseline[0]}']
        if workload == 'mixed':
            switches.append('+TX_WRITE_NEIGHBOR')
        scenario(run, args, executable, parameters, workload, 17,
                 f'{workload}-17-replay', switches,
                 coverage_class='detector-qualification' if workload == 'mixed' else 'legal')
    for index, fault in enumerate(('write-byte', 'write-address', 'live-cell'), start=1):
        scenario(run, args, executable, parameters, 'mixed', 17, fault,
                 (f'+TX_WRITE_FAULT={index}',), 'MEMORY_TX_WRITE_MUTATION_PASS',
                 coverage_class='expected-negative')

    records = [directed, *outcomes.values()]
    if any(record is None for record in records):
        case(run, 'sv-coverage-closure').finish('NOT_RUN', 'A coverage input did not complete')
        return
    index = run.path / 'coverage-inputs.txt'
    index.write_text(''.join(f'{record[1]}\n' for record in records))
    simulate(run, args, executable, 'sv-coverage-closure', parameters,
             'MEMORY_TX_CANDIDATE_PASS' if args.action == CANDIDATE else 'MEMORY_TX_PREPARATION_PASS',
             (f'+TX_CLOSURE={index}',))


def service_suite(run, args, executable, parameters):
    prefix = run.path / 'service-lengths'
    lengths = (60, 64, 65, 72, 129, 1536)
    for ingress in range(4):
        rng = random.Random(104729 + ingress)
        path = prefix.parent / f'{prefix.name}-{ingress}.txt'
        path.write_text(''.join(f'{rng.choice(lengths)}\n' for _ in range(2048 + 9216 + 1)))
    modes = ('60', '65', '1536', 'mix', 'independent', 'balanced')
    for mode in (args.service_mode,) if args.service_mode else modes:
        scenario(run, args, executable, parameters, 'mixed', 17, f'service-{mode}',
                 (f'+TX_SERVICE={mode}', f'+TX_SERVICE_LENGTHS={prefix}'))


def git(*argv, cwd=ROOT):
    return subprocess.check_output(['git', *argv], cwd=cwd, text=True, timeout=60).strip()


def production_identity(candidate, dv):
    registration = registered_merge()
    if candidate == registration['merged_production_revision']:
        return verify_merged_checkout(dv, registration)
    return {}


def bind_candidate(run, args, registered, identity):
    parents = git('rev-list', '--parents', '-n', '1', 'HEAD').split()[1:]
    if parents != [args.dv_revision, args.candidate_revision] or git('status', '--porcelain'):
        raise ValueError('Use the clean, isolated DV and RTL candidate merge')

    inputs = registered['sources'] + registered['headers']
    hdl = {Path(name).name for name in inputs}
    if len(hdl) != len(inputs) or any(name.startswith('dv/designer/') for name in inputs):
        raise ValueError('Ambiguous or non-independent candidate input')
    for name in inputs:
        includes = re.findall(r'(?m)^\s*`include\s+"([^"]+)"', (ROOT / name).read_text())
        if not set(includes) <= hdl | {'uvm_macros.svh'}:
            raise ValueError(f'Unregistered include in {name}')

    for name in identity:
        owner = args.candidate_revision if name.startswith('rtl/') else args.dv_revision
        if git('hash-object', '--no-filters', name) != git('rev-parse', f'{owner}:{name}'):
            raise ValueError(f'Build input differs byte for byte from {owner}: {name}')
    installation = args.installation.resolve()
    stamp = installation / '.tools/setup.json'
    uvm = installation / '.deps/src/uvm/src'
    registration = registered_merge()
    merged = args.candidate_revision == registration['merged_production_revision']
    if merged:
        # Check the effective build filesystem, including ignored shadow files.
        production = verify_merged_checkout('HEAD', registration, worktree=True, uvm=uvm)
        if production != production_identity(args.candidate_revision, args.dv_revision):
            raise ValueError('Effective Memory/TX production identity differs from the DV checkout')
    else:
        production = {}
        source_set = FORMAL if args.formal else CANDIDATE
        build_inputs(WorktreeInputs(ROOT, GitInputs(ROOT, 'HEAD')), source_set, registered,
                     None if args.formal else uvm)
    tool_files = {}
    tools = ('sby', 'yosys', 'yosys-smtbmc', DEFAULT_SOLVER, 'yosys-abc') if args.formal else (
        'verilator', 'verilator_bin', 'verilator_coverage')
    for name in tools:
        path = shutil.which(name)
        if not path or not Path(path).resolve().is_relative_to(installation / '.tools/install'):
            raise ValueError(f'Use the locked {name}')
        tool_files[name] = {'path': path, 'sha256': sha(path)}
    if not args.formal:
        for name in ('make', os.environ.get('CXX') or 'g++'):
            path = shutil.which(name)
            if path:
                tool_files[name] = {'path': path, 'sha256': sha(path)}
    run.provenance.update(candidate_revision=args.candidate_revision, dv_revision=args.dv_revision,
                          effective_tree=git('rev-parse', 'HEAD^{tree}'),
                          toolchain_setup_sha256=sha(stamp), build_tool_identities=tool_files,
                          locked_uvm_digests=json.loads(stamp.read_text())['uvm_digests'],
                          **production)


def store_case(run, args, profile, latency, registered, replacements=None):
    build = case(run, 'store-plant-build' if replacements else 'store-pin-build')
    top = 'memory_tx_store_bench'
    modules = ('tm_multi_fixed', 'tm_payload_flat', 'tm_payload_banked',
               'tm_payload_store', 'memory_tx_store_bench')
    paths = [name for name in registered['sources'] if Path(name).stem in modules]
    if replacements:
        paths = [replacements.get(name, name) for name in paths]
    executable = build.path / 'obj' / f'V{top}'
    parameters = {'profile': profile, 'latency': latency, 'stage': 'store'}
    build.data['parameters'] = parameters
    coverage_flags = code_coverage_configuration(build, registered)
    step = build.execute(['verilator', '--binary', '--timing', '--assert', *coverage_flags,
                          '--timescale', '1ns/1ps', '--build-jobs', str(args.jobs),
                          *('+incdir+' + name for name in registered['include_dirs']), *paths,
                          '--top-module', top, '--Mdir', executable.parent,
                          f'-GPROFILE={PROFILES[profile]}', f'-GMEM_RD_LATENCY={latency}'],
                         timeout=args.build_timeout, stem='compile')
    if IGNORED.search(output(step)):
        build.finish('UNSUPPORTED', 'Required SystemVerilog construct was ignored')
        return
    if step['result'] != 'PASS':
        build.finish(step['result'], step['first_failure'])
        return
    if not executable.is_file():
        build.finish('TOOL_ERROR', 'Expected store simulation executable is absent')
        return
    build.finish('PASS')
    positive = 'MEMORY_TX_STORE_PASS'
    negative = 'MEMORY_TX_RTL_MUTATION_PASS'
    witness = ('+TX_STORE_PLANT_WITNESS',)
    mutation = '+TX_PLANT_bank-select'
    if replacements:
        trials = (
            ('bank-select-fault', (*witness, mutation, '+TX_PLANT_DETECTOR=STORE_READ_DATA'), negative),
            ('bank-select-neighbor', (*witness, mutation, '+TX_PLANT_NEIGHBOR'), positive),
        )
    elif args.rtl_mutations:
        trials = (('bank-select-original', witness, positive),)
    else:
        trials = (('store-pin-walk', (), positive),)
    for name, switches, marker in trials:
        coverage_class = 'detector-qualification' if args.rtl_mutations else 'legal'
        simulate(run, args, executable, name, parameters, marker, switches, coverage_class=coverage_class)
    if not args.keep_build and executable.parent.is_dir():
        shutil.rmtree(executable.parent)


def combine_candidate(args, argv):
    run = Run(args.output / f'{CANDIDATE}-binding-{uuid4().hex[:8]}', source_paths=TOOL_INPUTS)
    binding = case(run, 'candidate-identity')
    binding.data['parameters'] = {'candidate_revision': args.candidate_revision}
    worktree = run.path / 'sources'
    try:
        if not re.fullmatch('[0-9a-f]{40}', args.candidate_revision or ''):
            raise ValueError('A full candidate commit SHA is required')
        if git('status', '--porcelain'):
            raise ValueError('Candidate execution requires a clean DV checkout')
        expected = git('rev-parse', '--verify', f'{args.candidate_revision}^{{commit}}')
        if expected != args.candidate_revision:
            raise ValueError('Candidate SHA does not identify a commit')
        dv = git('rev-parse', 'HEAD')
        merged_identity = production_identity(expected, dv)
        if not merged_identity and git('diff', '--name-only', f'{expected}...{dv}', '--', 'rtl'):
            raise ValueError('The DV revision changes production RTL')
        tree = git('merge-tree', '--write-tree', dv, expected)
        combined = git('-c', 'user.name=Memory TX qualification',
                       '-c', 'user.email=verification@localhost',
                       'commit-tree', tree, '-p', dv, '-p', expected,
                       '-m', 'Combine independent memory TX DV with the candidate')
        git('worktree', 'add', '--quiet', '--detach', str(worktree), combined)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        binding.finish('TOOL_ERROR', str(error))
        return run.finish()

    binding.finish('PASS', candidate_revision=expected, dv_revision=dv,
                   effective_tree=tree, combined_revision=combined, **merged_identity)
    run.finish()
    try:
        process = subprocess.run([sys.executable, 'tools/multi_egress_memory_tx.py', *argv,
                                  '--dv-revision', dv, '--installation', str(args.installation.resolve()),
                                  '--output', str(args.output)], cwd=worktree, check=False)
        return process.returncode
    finally:
        captures = worktree / '.build/runs/failures'
        if captures.is_dir():
            shutil.copytree(captures, ROOT / '.build/runs/failures', dirs_exist_ok=True)
        git('worktree', 'remove', str(worktree))


def campaign(args, profile, latency, suite, stage=None):
    source_set = suite['source_set']
    declared = read(f'sources/{source_set}.json')
    registered = sources(source_set)
    identity = [*TOOL_INPUTS, *CONTRACTS, f'verification/{SUITES}',
                f'verification/sources/{source_set}.json',
                *registered['sources'], *registered['headers']]
    production = args.action == CANDIDATE
    if production:
        identity.append(f'verification/sources/{PREPARATION}.json')
        identity.append('tools/memory_tx_mutations.py')
    boundary = f'-{stage}' if stage else ''
    run = Run(args.output / f'{args.action}-{profile}-l{latency}{boundary}-{uuid4().hex[:8]}',
              profile, source_paths=identity)
    run.scope = {
        'A': 'Production tm_memory_tx with modeled callers and RAM',
        'B': 'Production tm_memory_tx_system and payload store',
        'C': 'Production tm_memory_tx_pooled and payload store',
    }.get(stage, 'Independent memory and TX signal fixture')
    try:
        uvm = checked_toolchain(args.installation.resolve())
        if production:
            bind_candidate(run, args, registered, identity)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        case(run, 'source-and-tool-identity').finish('TOOL_ERROR', str(error))
        return run.finish()
    replacements = {}
    disposable_rtl = {}
    if args.rtl_mutations:
        try:
            replacements = create_plants(ROOT, run.path / 'disposable-rtl')
        except (OSError, ValueError) as error:
            case(run, 'mutation-identity').finish('TOOL_ERROR', str(error))
            return run.finish()
        disposable_rtl = {
            source: {'path': str(path), 'sha256': sha(path)} for source, path in replacements.items()
        }
    if args.store_only or (stage == 'B' and not args.workload and not args.rtl_mutations):
        store_case(run, args, profile, latency, registered)
        if replacements:
            run.provenance['disposable_rtl'] = disposable_rtl
            store_case(run, args, profile, latency, registered, replacements)
        if args.store_only:
            if not args.rtl_mutations:
                publish_code_coverage(run)
            return run.finish()
    build = case(run, 'uvm-build')
    build.data['parameters'] = {'profile': profile, 'latency': latency}
    if production:
        build.data['parameters']['stage'] = stage
    top = declared['top']
    executable = build.path / 'obj' / f'V{top}'
    command = ['verilator', '--binary', '--timing', '--assert', '--coverage-user', '--timescale', '1ns/1ps',
               '--replication-limit', '65536',
               '+define+UVM_NO_DPI', '--build-jobs', str(args.jobs), '--output-groups', '4',
               '--output-split', '20000', '--output-split-cfuncs', '500', '-CFLAGS', '-O0',
               '+incdir+' + str(uvm), str(uvm / 'uvm_pkg.sv'),
               *('+incdir+' + name for name in registered['include_dirs']),
               *registered['sources'],
               '--top-module', top, '--Mdir', str(executable.parent),
               f'-GPROFILE={PROFILES[profile]}', f'-GLATENCY={latency}']
    if production:
        command.extend(('+define+MEMORY_TX_PRODUCTION', f'-GSTAGE={"ABC".index(stage)+1}'))
        if not args.rtl_mutations:
            command[1:1] = code_coverage_configuration(build, registered, uvm)
    version = build.execute(['verilator', '--version'], timeout=30, stem='version')
    run.versions['verilator'] = output(version).strip()
    if compile_uvm(build, args, command, executable):
        try:
            if args.rtl_mutations:
                qualify_uvm_plants(run, args, executable, build.data['parameters'],
                                   command, replacements, disposable_rtl)
            else:
                execute_suite(run, args, executable, build.data['parameters'])
                if production:
                    publish_code_coverage(run)
        finally:
            if not args.keep_build and executable.parent.exists():
                shutil.rmtree(executable.parent)
    return run.finish()


def compile_uvm(build, args, command, executable):
    step = build.execute(command, timeout=args.build_timeout, stem='compile')
    if IGNORED.search(output(step)):
        return build.finish('UNSUPPORTED', 'Required SystemVerilog construct was ignored')
    if step['result'] != 'PASS':
        return build.finish(step['result'], step['first_failure'])
    if not executable.is_file():
        return build.finish('TOOL_ERROR', 'Expected simulation executable is absent')
    return build.finish('PASS')


def qualify_uvm_plants(run, args, executable, parameters, command, replacements, disposable_rtl):
    plants = (args.only_plant,) if args.only_plant else tuple(
        plant for plant in DETECTORS if plant != 'bank-select')
    for plant in plants:
        scenario(run, args, executable, parameters, None, 0, f'plant-{plant}-original',
                 (f'+TX_PLANT_WITNESS={plant}',), coverage_class='detector-qualification')
    if not args.keep_build:
        shutil.rmtree(executable.parent)
    run.provenance['disposable_rtl'] = disposable_rtl
    build = case(run, 'uvm-plant-build')
    build.data['parameters'] = parameters
    modified_executable = build.path / 'obj' / executable.name
    overlay_command = [replacements.get(arg, arg) for arg in command]
    overlay_command[overlay_command.index('--Mdir') + 1] = str(modified_executable.parent)
    try:
        if not compile_uvm(build, args, overlay_command, modified_executable):
            return
        if scenario(run, args, modified_executable, parameters, None, 0, 'plant-baseline',
                    coverage_class='rtl-overlay') is None:
            case(run, 'rtl-plants').finish('NOT_RUN', 'Disposable build failed without a plant selected')
            return
        for plant in plants:
            switches = (f'+TX_PLANT_WITNESS={plant}', f'+TX_PLANT_{plant}')
            scenario(run, args, modified_executable, parameters, None, 0, f'plant-{plant}-fault',
                     (*switches, f'+TX_PLANT_DETECTOR={DETECTORS[plant]}'), 'MEMORY_TX_RTL_MUTATION_PASS',
                     coverage_class='rtl-overlay')
            scenario(run, args, modified_executable, parameters, None, 0, f'plant-{plant}-neighbor',
                     (*switches, '+TX_PLANT_NEIGHBOR'), coverage_class='rtl-overlay')
    finally:
        if not args.keep_build and modified_executable.parent.exists():
            shutil.rmtree(modified_executable.parent)


def publish_code_coverage(run):
    legacy, legal = {}, {}
    selected, excluded, missing = [], [], []
    parameters = {}
    for item in run.cases:
        if item.data['result'] != 'PASS':
            continue
        classification = item.data.get('coverage_class')
        coverage = item.data['artifacts'].get('simulator_coverage')
        if not classification:
            continue
        signoff = classification == 'legal' and not item.data.get('disposable_rtl')
        if not coverage or not Path(coverage).is_file():
            if signoff:
                missing.append(item.data['test'])
            continue
        record = {'test': item.data['test'], 'classification': classification,
                  'artifact': coverage, 'sha256': sha(coverage)}
        (selected if signoff else excluded).append(record)
        if signoff:
            parameters = item.data['parameters']
        for key, count in native_points(Path(coverage)).items():
            if item.data['test'] != 'directed-legal':
                legacy[key] = legacy.get(key, 0) + count
            if signoff:
                legal[key] = legal.get(key, 0) + count
    adjusted = legal.copy()
    unhit = []
    for key, value in sorted(legal.items()):
        if value:
            continue
        fields = coverage_fields(key)
        disposition, evidence = coverage_disposition(fields, parameters)
        unhit.append(dict(fields, disposition=disposition, evidence=evidence))
        if disposition != 'unresolved':
            del adjusted[key]
    report = run.path / 'code-coverage.json'
    report.write_text(json.dumps({
        'hit': sum(value > 0 for value in legal.values()), 'total': len(legal),
        'denominators': coverage_totals(legal), 'legacy_selection': coverage_totals(legacy),
        'after_exclusions': coverage_totals(adjusted), 'unhit': unhit,
        'selected_cases': selected, 'excluded_cases': excluded, 'missing_cases': missing,
        'review_open': sum(point['disposition'] == 'unresolved' for point in unhit),
        'scope': ['production memory and TX modules', 'scheduler, queue and pool internals excluded',
                  'native toggle width limit 512'],
    }, indent=2) + '\n')
    result = case(run, 'native-coverage-collection')
    result.data['parameters'] = parameters
    result.data['artifacts']['native_coverage_review'] = str(report)
    reconciliation = result.path / 'native-reconciliation.json'
    if legal and not missing:
        merged = result.path / 'legal-native.dat'
        step = result.execute(['verilator_coverage', '--write', str(merged),
                               *(item['artifact'] for item in selected)], timeout=180, stem='merge')
        independent = native_points(merged) if step['result'] == 'PASS' and merged.is_file() else {}
        reconciliation.write_text(json.dumps({
            'result': 'PASS' if independent == legal else 'FAIL', 'selected_cases': selected,
            'counts': coverage_totals(independent), 'point_counts_equal': independent == legal,
            'native_merge_sha256': sha(merged) if merged.is_file() else None,
            'candidate_revision': run.provenance['candidate_revision'],
            'dv_revision': run.provenance['dv_revision'],
        }, indent=2) + '\n')
        result.data['artifacts']['native_reconciliation'] = str(reconciliation)
        if independent != legal:
            result.finish('FAIL', 'Independent Verilator merge differs from legal native counters')
            return
        catalog = run.path / 'native-points.json.gz'
        coverage_config = {item.data['coverage_configuration_sha256'] for item in run.cases
                           if 'coverage_configuration_sha256' in item.data}
        uvm_filter = next((item.data.get('coverage_configuration_sha256') for item in run.cases
                           if item.data['test'] == 'uvm-build'), None)
        with gzip.open(catalog, 'wt') as stream:
            json.dump({'parameters': parameters, 'candidate_revision': run.provenance['candidate_revision'],
                       'dv_revision': run.provenance['dv_revision'],
                       'verilator_sha256': run.provenance['build_tool_identities']['verilator']['sha256'],
                       'coverage_filters': sorted(coverage_config), 'uvm_filter': uvm_filter, 'points': legal,
                       'unhit': unhit}, stream, separators=(',', ':'))
        result.data['artifacts']['native_point_catalog'] = str(catalog)
    if not legal or missing:
        result.finish('TOOL_ERROR', 'Missing native database for legal production stimulus')
    else:
        result.finish('PASS')
    print(f'{sum(value > 0 for value in legal.values())}/{len(legal)} legal production code points: {report}',
          flush=True)


def formal_campaign(args, profile, latency):
    registry_path = f'sources/{FORMAL}.json'
    declared = read(registry_path)
    registered = sources(FORMAL)
    identity = [*TOOL_INPUTS, *CONTRACTS, 'tools/formal_solver.py', 'tools/formal_symbols.py',
                'tools/memory_tx_mutations.py',
                f'verification/{registry_path}', *registered['sources'], *registered['headers']]
    run = Run(args.output / f'{FORMAL}-{profile}-l{latency}-{uuid4().hex[:8]}',
              profile, source_paths=identity)
    partition = 'store' if args.formal_store else args.formal_partition
    if args.formal_plant == 'issue-full':
        partition = 'slots'
    if args.formal_plant == 'early-descriptor':
        partition = 'returns'
    if args.formal_plant == 'stalled-return':
        partition = 'return_path'
    if args.formal_plant in OWNERSHIP_PLANTS:
        partition = 'ownership'
    run.scope = {
        'store': 'FP-TX tracked-address store partition, one symbolic data bit',
        'arbiter': 'FP-TX production read arbiter with independent symbolic requesters',
        'slots': 'FP-TX production slot partition with arbitrary ready and one payload bit',
        'returns': 'FP-TX production return partition with independent acceptance inputs',
        'return_path': 'FP-TX production controller and return path with a legal one-cell caller',
        'reader': 'FP-TX production reader with repeated modeled two-slot ownership',
        'serializer': 'FP-TX production serializer with arbitrary legal lengths, stalls and payloads',
        'wiring': 'FP-TX production controller wiring and independently delayed issue route',
        'links': 'FP-TX full-depth link array with one arbitrary tracked address',
        'overlap': 'FP-TX full composition with three sequential frames per egress',
        'ownership': 'FP-TX lane ownership with real frame slots, reader, route, slots and serializer',
    }.get(partition, 'FP-TX composed production model with one committed two-cell frame per egress')
    task = case(run, (args.formal_plant + '-neighbor' if args.formal_neighbor else
                      args.formal_plant or args.formal))
    replacements = {}
    try:
        checked_toolchain(args.installation.resolve())
        bind_candidate(run, args, registered, identity)
        task.data.update(run.provenance)
        if args.formal_plant:
            replacements = create_plants(ROOT, task.path / 'disposable-rtl', args.formal_plant)
            task.data['disposable_rtl'] = {
                source: {'path': str(path), 'sha256': sha(path)} for source, path in replacements.items()
            }
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        task.finish('TOOL_ERROR', str(error))
        return run.finish()

    top = f'memory_tx_{partition}_formal' if partition else declared['top']
    depth = args.formal_depth
    mode = 'prove' if args.formal == 'prove-pdr' else args.formal
    engine = 'abc pdr' if args.formal == 'prove-pdr' else smtbmc_engine()
    script = ' '.join([*(f'-I{ROOT / path}' for path in registered['include_dirs']),
                       *(str(replacements.get(path, ROOT / path)) for path in registered['sources'])])
    config = task.path / 'fp-tx.sby'
    cone_check = ''
    parameters = ''
    if partition == 'ownership':
        property_counts = {'a_cell_conservation': 1, 'a_head_owner': 1, 'a_issue_order': 1,
                           'a_return_lifetime': 1, 'a_promotion_issue': 1, '*.a_entry_owner': 6,
                           'c_reset_outstanding': 1, 'c_prefetched_promotion': 1,
                           'c_concurrent_issue_capture_retire': 1}
        cone_check = ''.join(f'select -assert-count {count} c:{name}\n'
                             for name, count in property_counts.items())
        if args.formal_neighbor:
            neighbor = 1 if args.formal_plant == 'ownership-conservation' else 2
            parameters = f'-GMUTATION_NEIGHBOR={neighbor} '
    if args.formal_plant == 'stalled-return':
        cone_check = ('select -assert-count 1 c:a_return %ci* w:dut.stalled_finals %i\n'
                      'select -assert-count 1 c:a_return %ci* %a w:dut.returns.tx_present %i\n')
    config.write_text(f'[options]\nmode {mode}\ndepth {depth}\n\n[engines]\n{engine}\n'
                      f'\n[script]\nread_slang --top {top} -GPROFILE={PROFILES[profile]} '
                      f'-GMEM_RD_LATENCY={latency} {parameters}{script}\n'
                      f'select -assert-none t:$anyseq t:$anyconst\nprep -top {top}\n{cone_check}')
    proof = task.path / 'work'
    task.data['parameters'] = {'profile': profile, 'latency': latency, 'mode': mode,
                               'depth': depth, 'engine': engine, 'top': top,
                               'timeout_seconds': args.timeout}
    if args.formal_plant:
        task.data['parameters'].update(plant=args.formal_plant, legal_neighbor=args.formal_neighbor)
    task.data['artifacts'].update(config=str(config), proof=str(proof))
    task.data['formal_config_sha256'] = sha(config)
    step = task.execute(['sby', '-d', proof, config], timeout=args.timeout, stem='sby')
    transcript = output(step)
    result, reason = completed(step, 'DONE (PASS,')
    if result != 'TIMEOUT' and 'DONE (FAIL,' in transcript:
        result, reason = 'FAIL', 'Counterexample or unreached cover'
    if result != 'TIMEOUT' and 'DONE (UNKNOWN,' in transcript:
        result, reason = 'INCONCLUSIVE', 'Engine returned UNKNOWN'
    if args.formal_plant and not args.formal_neighbor and result in ('PASS', 'FAIL', 'INCONCLUSIVE'):
        name = FORMAL_PLANTS[args.formal_plant]
        failed_names = re.findall(r'Assert failed in [^:\n]+: ([^\n]+)', transcript)
        witness = proof / 'engine_0/trace.vcd'
        if (result == 'FAIL' and step['returncode'] == 2 and witness.is_file() and
                any(label.strip().split('.')[-1] == name for label in failed_names)):
            result, reason = 'PASS', None
            task.data['artifacts']['counterexample'] = str(witness)
        else:
            result, reason = 'FAIL', f'Missing named counterexample for {name}'
    result, reason = verify_solver(task, engine, transcript, result, reason)
    task.finish(result, reason)
    return run.finish()


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=(PREPARATION, CANDIDATE))
    parser.add_argument('--profile', choices=(*PROFILES, 'all'), default='all')
    parser.add_argument('--latency', choices=('1', '2', 'all'), default='all')
    parser.add_argument('--candidate-revision')
    parser.add_argument('--dv-revision', help=argparse.SUPPRESS)
    parser.add_argument('--stage', choices=('A', 'B', 'C', 'all'), default='all')
    parser.add_argument('--store-only', action='store_true')
    parser.add_argument('--service-only', action='store_true')
    parser.add_argument('--service-mode', choices=('60', '65', '1536', 'mix', 'independent', 'balanced'))
    parser.add_argument('--rtl-mutations', action='store_true')
    parser.add_argument('--only-plant', choices=tuple(DETECTORS))
    parser.add_argument('--formal', choices=('prove', 'prove-pdr', 'bmc', 'cover'))
    parser.add_argument('--formal-depth', type=int, default=48)
    parser.add_argument('--formal-store', action='store_true')
    parser.add_argument('--formal-partition',
                        choices=('arbiter', 'slots', 'store', 'returns', 'return_path', 'reader', 'serializer',
                                 'wiring', 'links', 'overlap', 'ownership'))
    parser.add_argument('--formal-plant', choices=tuple(FORMAL_PLANTS))
    parser.add_argument('--formal-neighbor', action='store_true')
    parser.add_argument('--workload', choices=WORKLOADS)
    parser.add_argument('--seed', type=int, default=17)
    parser.add_argument('--jobs', type=int, default=2, choices=range(1, 9))
    parser.add_argument('--timeout', type=int, default=300)
    parser.add_argument('--build-timeout', type=int, default=1200)
    parser.add_argument('--output', type=Path, default=ROOT / '.build/runs')
    parser.add_argument('--installation', type=Path, default=ROOT)
    parser.add_argument('--smoke', action='store_true')
    parser.add_argument('--keep-build', action='store_true')
    args = parser.parse_args(argv)
    if not 0 < args.timeout <= 3600 or not 0 < args.build_timeout <= 3600:
        parser.error('Timeouts must be in 1..3600 seconds')
    if args.service_only and args.profile != 'primary':
        parser.error('The composed service benchmark requires --profile primary')
    if args.service_mode and not args.service_only:
        parser.error('--service-mode requires --service-only')
    if args.formal_plant and (args.formal != 'bmc' or args.formal_store or args.formal_partition):
        parser.error('An RTL plant requires --formal bmc with its registered property selection')
    if args.formal_neighbor and args.formal_plant not in OWNERSHIP_PLANTS:
        parser.error('A legal formal neighbor requires a registered ownership plant')
    if args.formal_plant in OWNERSHIP_PLANTS and args.profile != 'small':
        parser.error('Ownership plants use the small-profile fragmentation harness')
    if args.rtl_mutations and args.action != CANDIDATE:
        parser.error('RTL plants require the production candidate command')
    if args.only_plant and not args.rtl_mutations:
        parser.error('--only-plant requires --rtl-mutations')
    if args.only_plant == 'bank-select' and not args.store_only:
        parser.error('The bank-select plant requires --store-only --latency 2')
    if args.store_only and args.rtl_mutations and (args.latency != '2' or
                                                   args.only_plant not in (None, 'bank-select')):
        parser.error('Store mutation qualification requires the bank-select plant at latency 2')
    args.output = args.output.resolve()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    suites = read(SUITES)
    if args.action == CANDIDATE and not args.dv_revision:
        return combine_candidate(args, argv)
    suite = suites['candidate' if args.action == CANDIDATE else 'preparation']
    if args.formal:
        return max((formal_campaign(args, profile, latency)
                    for profile in suite['profiles'] if args.profile in ('all', profile)
                    for latency in suite['read_latencies'] if args.latency in ('all', str(latency))),
                   default=1)
    stages = (('B',) if args.store_only or args.service_only else
              (tuple('ABC') if args.stage == 'all' else (args.stage,)))
    results = [
        campaign(args, profile, latency, suite, stage)
        for profile in suite['profiles'] if args.profile in ('all', profile)
        for latency in suite['read_latencies'] if args.latency in ('all', str(latency))
        for stage in (stages if args.action == CANDIDATE else (None,))
    ]
    return max(results, default=1)


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
