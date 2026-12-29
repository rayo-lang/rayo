"""Says which of the jobs that build and run code a change needs, for CI and for a run on a Mac alike:

    git diff --name-only --no-renames main HEAD | python3 scripts/select_jobs.py

It reads the changed paths, relative to the package's root, one a line. It prints `code=true` where the test jobs
have work to do, `install=true` where the toolchain has to be installed and tried, and `false` for either otherwise.
"""

import re
import sys

from select_tests import can_change_tests

# The scripts the test jobs run, whose change needs those jobs even where it reaches no test.
CODE_SCRIPTS = re.compile(r'^scripts/((select_tests|run_affected_tests|check_imports|check_style)\.py$|style/)')

# The install builds the release `rayo` and `rayoc` from the sources and the manifest, against the LLVM the pin names,
# with the install script and the version it installs, in a job that the workflow and its own actions set up. A script
# then runs every version's proof program with them, and compares what each prints with its expected output, whose line
# endings `.gitattributes` keeps. The job also runs the install script's tests, some of them Windows' alone.
INSTALL_PATHS = re.compile(r'''
    ^(Sources|examples/v[0-9.]+)/
    | ^Package\.(swift|resolved)$
    | ^scripts/((test_)?install_toolchain|run_proof_programs)\.py$
    | ^(llvm-release\.json|\.gitattributes)$
    | ^\.github/(workflows/ci\.yml$|actions/)
''', re.VERBOSE)


def needs_code_jobs(changed_paths):
    """Whether the test jobs have anything to build, check or test for a change to these paths."""
    return any(can_change_tests(path) or CODE_SCRIPTS.search(path) for path in changed_paths)


def needs_install(changed_paths):
    """Whether a change to these paths can change what the install does, or what the installed toolchain does."""
    return any(INSTALL_PATHS.search(path) for path in changed_paths)


def main(arguments, standard_input):
    if arguments:
        print('usage: select_jobs.py < changed-paths', file=sys.stderr)
        return 2
    paths = [line for line in standard_input.read().splitlines() if line]
    for name, needed in [('code', needs_code_jobs(paths)), ('install', needs_install(paths))]:
        print(f"{name}={'true' if needed else 'false'}")
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:], sys.stdin))
