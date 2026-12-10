#!/usr/bin/env python3
"""Qualify the installed SBY to yosys-smtbmc to Bitwuzla execution path."""
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
from uuid import uuid4

from evidence import Case, ROOT, Run, output, sha, utc
from setup_bitwuzla import EXECUTABLE, LOCK, PREFIX, STAMP, check_version

FIXTURE = ROOT / 'tests/toolchain/bitwuzla_smoke.sv'


def bitwuzla_installation(root=ROOT):
    prefix = root / PREFIX.relative_to(ROOT)
    executable = root / EXECUTABLE.relative_to(ROOT)
    stamp = root / STAMP.relative_to(ROOT)
    record = json.loads(stamp.read_text())
    pin = json.loads(LOCK.read_text())
    if (record['release'] != pin or shutil.which('bitwuzla') != str(executable)
            or not executable.resolve().is_relative_to(prefix)
            or sha(executable) != record['files'][str(EXECUTABLE.relative_to(ROOT))]):
        raise ValueError('Use the pinned Bitwuzla installation from make setup-bitwuzla')
    record['version'] = check_version(executable, pin['version'])
    return record


def qualify(case, mode, expected):
    work = case.path / 'work'
    config = case.path / 'smoke.sby'
    define = '-D WRONG_BOUND ' if expected else ''
    config.write_text(f'[options]\nmode {mode}\ndepth 3\n\n[engines]\nsmtbmc bitwuzla\n'
                      f'\n[script]\nread -formal -sv {define}{FIXTURE}\n'
                      'prep -top bitwuzla_smoke\n')
    # Observe the actual solver argv and make a fallback fail even if it could
    # otherwise produce the expected verdict.
    wrappers = case.path / 'solver-path'
    wrappers.mkdir()
    calls = case.path / 'solver-argv.txt'
    fallback = case.path / 'unexpected-z3.txt'
    for name, script in {
        'bitwuzla': f'echo {shlex.quote(str(EXECUTABLE))} "$@" >> {shlex.quote(str(calls))}\n'
                    f'exec {shlex.quote(str(EXECUTABLE))} "$@"\n',
        'z3': f'echo "$@" >> {shlex.quote(str(fallback))}\nexit 1\n',
    }.items():
        path = wrappers / name
        path.write_text('#!/bin/sh\n' + script)
        path.chmod(0o755)
    case.data['artifacts'].update(formal_config=str(config), solver_argv=str(calls),
                                  proof_output=str(work), unexpected_solver=str(fallback))
    step = case.execute(['env', f'PATH={wrappers}:{os.environ["PATH"]}',
                         PREFIX / 'bin/sby', '-f', '-d', work, config], timeout=60, stem='sby')
    report = output(step)
    argv = calls.read_text().splitlines() if calls.is_file() else []
    properties = re.findall(r'Assert failed in [^:\n]+: ([^\n]+)', report)
    state = work / 'status'
    verdict = state.read_text().split()[0] if state.is_file() and state.stat().st_size else None
    wave = work / 'engine_0/trace.vcd'
    case.data.update(solver_commands=argv, smtbmc_commands=[
        line.split('starting process ', 1)[1] for line in report.splitlines()
        if 'starting process ' in line and 'yosys-smtbmc' in line
    ], verdict=verdict, properties=properties, expected_property=expected)
    if step['result'] == 'TIMEOUT':
        case.finish('TIMEOUT', step['first_failure'])
    elif (fallback.exists() or f'{EXECUTABLE} --lang smt2' not in argv or
          not case.data['smtbmc_commands'] or
          any(' -s bitwuzla ' not in cmd for cmd in case.data['smtbmc_commands'])):
        case.finish('TOOL_ERROR', 'Missing Bitwuzla invocation or unexpected solver')
    elif expected:
        if (step['returncode'] == 2 and verdict == 'FAIL' and properties == [expected]
                and wave.is_file() and wave.stat().st_size):
            case.data['artifacts']['counterexample'] = str(wave)
            case.finish('PASS')
        else:
            case.finish('FAIL', f'Expected a named counterexample for {expected}')
    elif step['returncode'] == 0 and verdict == 'PASS' and 'successful proof by k-induction' in report:
        case.finish('PASS')
    else:
        case.finish('FAIL', 'Expected a completed k-induction proof')


def main():
    run = Run(ROOT / '.build/runs' / f'formal-smoke-bitwuzla-{utc().replace(":", "")}-{uuid4().hex[:8]}')
    try:
        os.environ.update(json.loads((ROOT / '.tools/environment.json').read_text()))
        for name in ('sby', 'yosys', 'yosys-smtbmc'):
            if shutil.which(name) != str(PREFIX / 'bin' / name):
                raise ValueError(f'{name} must come from the locked installation')
        installation = bitwuzla_installation()
        run.provenance['bitwuzla_installation'] = installation
        run.versions['bitwuzla'] = installation['version']
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        Case(run, 'bitwuzla-installation').finish('TOOL_ERROR', str(error))
    else:
        qualify(Case(run, 'bitwuzla-prove'), 'prove', None)
        qualify(Case(run, 'bitwuzla-counterexample'), 'bmc', 'a_wrong_bound')
    return run.finish()


if __name__ == '__main__':
    sys.exit(main())
