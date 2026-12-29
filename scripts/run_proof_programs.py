"""Has an installed toolchain alone build and run every version's proof program, in debug and in release builds:

    python3 scripts/run_proof_programs.py --bin <the bin of the toolchain's home>

Nothing but that `bin` is on the search path, and no variable names another place to look, so a toolchain that lacks
a tool of its own fails. So that one which lacks a library fails too, first move the LLVM it was built against where
nothing looks for it.
"""

import argparse
import difflib
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile

# The variables that would stand in for a part the toolchain lacks: the compiler `rayo` runs, and where clang, the
# linker and the loader look besides their own places. macOS's own Python sets some of them for what it runs.
FOREIGN_VARIABLES = re.compile(r'RAYOC|SDKROOT|CPATH|C_INCLUDE_PATH|LIBRARY_PATH|COMPILER_PATH|LD_LIBRARY_PATH|DYLD_.*')


def main(root, arguments):
    parser = argparse.ArgumentParser(prog='run_proof_programs.py',
                                     description='Runs the proof programs with an installed toolchain alone.')
    parser.add_argument('--bin', required=True, help="the 'bin' that holds the toolchain's 'rayo'")
    bin_folder = os.path.abspath(parser.parse_args(arguments).bin)

    if shutil.which('rayo', path=bin_folder) is None:
        print(f"run_proof_programs.py: {bin_folder} holds no 'rayo'", file=sys.stderr)
        return 1

    # Each program is named by its path in the clone, where it runs.
    paths = sorted(glob.glob(os.path.join(glob.escape(root), 'examples', 'v[0-9]*', '*.rayo')))
    programs = [os.path.relpath(path, root) for path in paths]
    if not programs:
        print(f'run_proof_programs.py: {root} holds no proof program', file=sys.stderr)
        return 1

    # Every run is made and checked, so one call reports every failure.
    passed = [run_passes(root, bin_folder, program, build) for program in programs for build in ['debug', 'release']]
    return 0 if all(passed) else 1


def run_passes(root, bin_folder, program, build):
    """Runs a proof program, says what is wrong with the run, and returns whether nothing is."""
    problems = run_problems(root, bin_folder, program, build)
    # GitHub shows a line of this form beside the file it names.
    prefix = f"::error file={program.replace(os.sep, '/')}::" if os.environ.get('GITHUB_ACTIONS') else ''
    for problem in problems:
        print(f'{prefix}{program}: its {build} build {problem}', file=sys.stderr, flush=True)
    if not problems:
        print(f'{program}, {build} build: passed', flush=True)
    return not problems


def run_problems(root, bin_folder, program, build):
    """What is wrong with a run of a proof program, which is to exit with 0, write no error and print the output that
    stands beside the program."""
    # Files take what the run writes, since a pipe would stay open for anything the program left running.
    with tempfile.TemporaryFile() as output, tempfile.TemporaryFile() as errors:
        status = subprocess.run(rayo_command() + ['run', f'--{build}', program], cwd=root,
                                env=toolchain_environment(bin_folder), stdin=subprocess.DEVNULL,
                                stdout=output, stderr=errors).returncode
        printed, error_text = written(output), written(errors)

    problems = []
    if status != 0:
        problems.append(f'exited with {status}')
    if error_text:
        problems.append('wrote errors:\n' + error_text.decode('utf-8', 'replace'))
    expected = os.path.join(root, os.path.splitext(program)[0] + '.out')
    if not os.path.exists(expected):
        problems.append('has no expected output beside it')
        return problems
    with open(expected, 'rb') as file:
        expected_output = file.read()
    if printed != expected_output:
        problems.append('printed other than its expected output:\n' + difference(expected_output, printed))
    return problems


def difference(expected, printed):
    lines = [output.decode('utf-8', 'backslashreplace').split('\n') for output in [expected, printed]]
    return '\n'.join(difflib.unified_diff(*lines, 'expected', 'printed', lineterm=''))


def toolchain_environment(bin_folder):
    """The environment of a shell whose search path holds the toolchain alone."""
    kept = {name: value for name, value in os.environ.items() if not FOREIGN_VARIABLES.fullmatch(name)}
    return dict(kept, PATH=bin_folder)


def rayo_command():
    """What runs the `rayo` on the search path. On Windows it's a batch file, which the command interpreter that
    ComSpec names runs, as it does for a user's shell, and which needs no search path either."""
    return [os.environ['ComSpec'], '/c', 'rayo'] if os.name == 'nt' else ['rayo']


def written(file):
    file.seek(0)
    return file.read()


if __name__ == '__main__':
    sys.exit(main(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), sys.argv[1:]))
