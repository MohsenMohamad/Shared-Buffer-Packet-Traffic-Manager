"""Select the project's SMTBMC solver and record its execution."""
import re

DEFAULT_SOLVER = 'bitwuzla'
SMT_SOLVERS = ('bitwuzla', 'z3')


def smtbmc_engine(solver=None, *, flags=()):
    selected = DEFAULT_SOLVER if solver is None else solver
    if selected not in SMT_SOLVERS:
        raise ValueError(f'Unsupported SMTBMC solver: {selected}')
    return ' '.join(('smtbmc', *flags, selected))


def verify_solver(case, engine, transcript, result, reason):
    if not engine.startswith('smtbmc '):
        return result, reason
    expected = engine.split()[-1]
    commands = [line.split('starting process ', 1)[1] for line in transcript.splitlines()
                if 'starting process ' in line and 'yosys-smtbmc' in line]
    solvers = re.findall(r'\bSolver: (\S+)', transcript)
    case.data.update(solver=expected, smtbmc_commands=commands, executed_solvers=solvers)
    if result == 'PASS' and (not commands or not solvers or
                             any(f' -s {expected} ' not in cmd for cmd in commands) or
                             set(solvers) != {expected}):
        return 'TOOL_ERROR', f'Missing or unexpected SMTBMC solver invocation for {expected}'
    return result, reason
