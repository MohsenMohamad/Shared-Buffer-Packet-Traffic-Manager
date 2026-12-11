"""Check the selected SMTBMC solver with a proof and a named counterexample."""
import re

from evidence import Case, ROOT, output
from formal_solver import verify_solver

FIXTURE = ROOT / 'tests/toolchain/bitwuzla_smoke.sv'


def qualify_solver_smoke(run, engine):
    for mode, expected in (('prove', None), ('bmc', 'a_wrong_bound')):
        case = Case(run, 'formal-solver-' + mode)
        work = case.path / 'work'
        config = case.path / 'smoke.sby'
        define = '-D WRONG_BOUND ' if expected else ''
        config.write_text(f'[options]\nmode {mode}\ndepth 3\n\n[engines]\n{engine}\n'
                          f'\n[script]\nread -formal -sv {define}{FIXTURE}\n'
                          'prep -top bitwuzla_smoke\n')
        case.data['artifacts'].update(formal_config=str(config), proof_output=str(work))
        step = case.execute(['sby', '-f', '-d', work, config], timeout=60, stem='sby')
        transcript = output(step)
        properties = re.findall(r'Assert failed in [^:\n]+: ([^\n]+)', transcript)
        state = work / 'status'
        verdict = state.read_text().split()[0] if state.is_file() and state.stat().st_size else None
        wave = work / 'engine_0/trace.vcd'
        if step['result'] != 'PASS' and (step['result'] == 'TIMEOUT' or verdict is None):
            result, reason = step['result'], step['first_failure']
        elif expected:
            if (step['returncode'] == 2 and verdict == 'FAIL' and properties == [expected]
                    and wave.is_file() and wave.stat().st_size):
                case.data['artifacts']['counterexample'] = str(wave)
                result, reason = 'PASS', None
            else:
                result, reason = 'FAIL', f'Expected a named counterexample for {expected}'
        elif step['returncode'] == 0 and verdict == 'PASS' and 'successful proof by k-induction' in transcript:
            result, reason = 'PASS', None
        else:
            result, reason = 'FAIL', 'Expected a completed k-induction proof'
        result, reason = verify_solver(case, engine, transcript, result, reason)
        case.finish(result, reason, engine=engine, engine_status=verdict,
                    properties=properties, expected_property=expected)
