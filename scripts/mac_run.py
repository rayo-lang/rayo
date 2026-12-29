"""Tests a commit on this Mac, and sets the result as the commit's `mac` status on GitHub:

    python3 scripts/mac_run.py

It takes the place of CI's macOS job, and does what that job would for the commit checked out in this worktree, which
has to be on GitHub already. It runs the tests the change reaches. Where the change calls for it, it also installs the
toolchain and has that toolchain alone run every version's proof program. The change is what the commit adds to
GitHub's `main`. A commit that is on `main` already gets every test and the install, as a release needs, and so does a
change to this script. A change that needs neither, such as one to the docs, passes at once, and its status says so.

The worktree must have no local change, and the run then tests a checkout of its own, so work in the worktree can go
on meanwhile. That checkout and its build stay in `.build/mac-run`, where the next run starts from them, and the rest
goes in a temporary folder. One run at a time can go on in a worktree.

It exits with 0 where the commit passes, 1 where it fails, 2 where the run couldn't start or be recorded, and 128 plus
the signal's number where a signal stopped it.
"""

import argparse
import contextlib
import glob
import os
import platform
import signal
import subprocess
import sys
import tempfile

from run_affected_tests import Failure, dump_package, git, plan
from select_jobs import needs_code_jobs, needs_install
from select_tests import selection, test_targets

# The repository on GitHub whose commits a run tests, and the name of the status it sets on them.
REPOSITORY = 'rayo-lang/rayo'
STATUS = 'mac'

# This script, whose change nothing but a whole run of it would try.
OWN_PATH = 'scripts/mac_run.py'

# What would have a command read or run something other than the checkout: the variables that point `rayo` and its
# tests elsewhere, and those that point git at another repository, which git sets for its hooks.
FOREIGN_VARIABLES = ('RAYO', 'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE')

# SwiftPM's cache of the manifest would hold on to the LLVM an earlier build found.
SWIFTPM_ARGUMENTS = ['--manifest-cache', 'none']


class Stopped(Exception):
    """A signal asked the run to stop."""


class Commands:
    """Runs one command at a time, until a signal asks the run to stop. The signal ends the command under way, with
    everything it started, and `run` then raises `Stopped`, so a stop is never noticed between two other steps."""

    def __init__(self, lock):
        self.lock = lock
        self.process = None
        self.signal = None

    def watch_signals(self):
        # A signal the run was started to ignore, as by `nohup`, stays ignored.
        for number in [signal.SIGINT, signal.SIGTERM, signal.SIGHUP]:
            if signal.getsignal(number) != signal.SIG_IGN:
                signal.signal(number, self.stop)

    def stop(self, number, _):
        self.signal = self.signal or number
        self.end_process()

    def end_process(self):
        if self.process is not None:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(self.process.pid, signal.SIGKILL)

    def check_for_stop(self):
        if self.signal is not None:
            raise Stopped()

    def run(self, arguments, folder, **options):
        """Runs a command in `folder`, and returns its exit status."""
        self.check_for_stop()

        # The command leads a process group, which a stop ends whole. It holds the worktree's lock as the run does, so
        # where the run is killed, no other starts until the command has ended too.
        self.process = subprocess.Popen(arguments, cwd=folder, stdin=subprocess.DEVNULL, start_new_session=True,
                                        pass_fds=[self.lock], **options)
        # A signal that came before the process was known here hasn't ended it.
        if self.signal is not None:
            self.end_process()
        status = self.process.wait()
        self.process = None

        self.check_for_stop()
        return status


def main(root, arguments, system):
    argparse.ArgumentParser(
        prog='mac_run.py', description="Tests the commit checked out here on this Mac, and sets its 'mac' status.",
    ).parse_args(arguments)

    try:
        if system != 'Darwin':
            raise Failure('a Mac run needs a Mac')
        for name in [name for name in os.environ if name.startswith(FOREIGN_VARIABLES)]:
            del os.environ[name]
        folder = os.path.join(root, '.build', 'mac-run')
        with worktree_lock(root, folder) as lock:
            commands = Commands(lock)
            commands.watch_signals()
            try:
                return record_run(root, os.path.join(folder, 'tree'), commands)
            except Stopped:
                return 128 + commands.signal
    except (Failure, OSError) as failure:
        print(f'mac_run.py: {failure}', file=sys.stderr)
        return 2


@contextlib.contextmanager
def worktree_lock(root, folder):
    """Holds the lock that keeps a second run out of the worktree. The system lets go of it once each process that
    holds it has ended, however it ended, so no stale lock is ever left."""
    # Windows has no such module, and the tests of this one are read there too.
    import fcntl

    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, 'lock'), 'w', encoding='utf-8') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Failure(f'a Mac run is under way in {root}, or something that one started still is')
        try:
            yield lock.fileno()
        finally:
            # A helper that a command left running holds the lock too, until it's let go of for all of them.
            fcntl.flock(lock, fcntl.LOCK_UN)


def record_run(root, tree, commands):
    """Tests the commit checked out in the worktree, sets its status, and returns the status to exit with."""
    # Decide what the commit needs, from a worktree that holds nothing else.
    commit = clean_commit(root)
    changed = changed_paths(root, commit)
    everything = changed is None or OWN_PATH in changed
    test = everything or needs_code_jobs(changed)
    install = everything or needs_install(changed)
    if not test and not install:
        set_status(commit, 'success', 'No test ran, and nothing was installed: the change touches nothing they read')
        return 0

    # The status is pending from the start, so a commit that isn't on GitHub is refused before the long part.
    set_status(commit, 'pending', 'A run on a Mac is under way')
    state, description = 'error', 'The run on a Mac stopped before it finished'
    try:
        with temporary_folder() as temporary:
            check_out(root, commit, tree)

            # The install runs even where a test failed, so one run reports both.
            results = [test_tree(tree, None if everything else changed, commands) if test else (True, 'no test ran'),
                       install_tree(tree, temporary, commands) if install else (True, 'no install needed'),
                       *changes_to_tree(tree)]
        passed = all(result for result, _ in results)
        state = 'success' if passed else 'failure'
        description = f'macOS {platform.mac_ver()[0]}: ' + '; '.join(words for _, words in results)
        return 0 if passed else 1
    finally:
        set_status(commit, state, description)


@contextlib.contextmanager
def temporary_folder():
    """A new folder for what the run doesn't keep, where what it runs puts its temporary files too."""
    outer = os.environ.get('TMPDIR')
    with tempfile.TemporaryDirectory(prefix='rayo-mac-run-') as folder:
        os.environ['TMPDIR'] = folder
        try:
            yield folder
        finally:
            if outer is None:
                del os.environ['TMPDIR']
            else:
                os.environ['TMPDIR'] = outer


def clean_commit(root):
    """The commit checked out in the worktree, which must hold no local change to it."""
    # Reading the status takes no lock, so it is in the way of no other git command in the worktree.
    changes = git(root, '--no-optional-locks', 'status', '--porcelain', '--untracked-files=all')
    if changes:
        raise Failure(f'the worktree has changes that its commit lacks; commit or remove them first:\n{changes}')
    return git(root, 'rev-parse', 'HEAD').strip()


def changed_paths(root, commit):
    """The paths the commit changes since it left GitHub's `main`, or None where it is a commit of `main`."""
    # GitHub is asked for `main` itself, since the worktree's own copy of it may be old.
    main_commit = github('commits/main', '--jq', '.sha')
    git(root, 'fetch', '--quiet', '--no-tags', '--no-write-fetch-head', '--no-auto-maintenance',
        f'https://github.com/{REPOSITORY}', main_commit)

    fork = git(root, 'merge-base', main_commit, commit).strip()
    if fork == commit:
        return None
    # A rename counts as its old path and its new one, as in CI.
    changed = git(root, 'diff', '--name-only', '--no-renames', '-z', fork, commit)
    return [path for path in changed.split('\0') if path]


def github(path, *arguments):
    """What GitHub answers to a request about the repository."""
    # In a session of its own, it isn't ended by the Ctrl-C that stops the run it reports.
    result = subprocess.run(['gh', 'api', f'repos/{REPOSITORY}/{path}', *arguments], capture_output=True, text=True,
                            start_new_session=True)
    if result.returncode != 0:
        raise Failure(f"'gh api' failed: {result.stderr.strip()}")
    return result.stdout.strip()


def set_status(commit, state, description):
    try:
        github(f'statuses/{commit}', '--silent', '-f', f'state={state}', '-f', f'context={STATUS}',
               '-f', f'description={description}')
    except Failure as failure:
        raise Failure(f"can't set the '{STATUS}' status of {commit} to '{state}'. If it isn't on GitHub yet, push it "
                      f'first. {failure}')
    print(f"Set the '{STATUS}' status of {commit} to '{state}': {description}", flush=True)


def check_out(root, commit, tree):
    """Has `tree` hold the files of the commit and, of an earlier run, only the build."""
    if not os.path.isdir(os.path.join(tree, '.git')):
        os.makedirs(tree, exist_ok=True)
        git(tree, 'init', '--quiet')
    # No other run uses the checkout, so a lock in it is one that git left when it was killed.
    for lock in glob.glob(os.path.join(tree, '.git', '*.lock')):
        os.remove(lock)

    # Git leaves the files that stay the same as they are, so the build compiles only what changed.
    git(tree, 'fetch', '--quiet', '--no-tags', '--depth=1', root, commit)
    git(tree, 'checkout', '--quiet', '--force', '--detach', commit)
    git(tree, 'clean', '--quiet', '-ffdx', '--exclude=/.build')


def changes_to_tree(tree):
    """What failed where the run changed the files it tests, whose results then aren't the commit's."""
    changes = git(tree, 'status', '--porcelain', '--untracked-files=all')
    if not changes:
        return []
    print(f'The run changed the files it tests:\n{changes}', file=sys.stderr)
    return [(False, 'the run changed the files it tests')]


def test_tree(tree, changed, commands):
    """Runs the tests that the changed paths reach, or every test for None. Returns whether they passed, and what to
    say of them."""
    # Select the test targets as a local run of the affected tests does.
    try:
        manifest = dump_package(tree, SWIFTPM_ARGUMENTS)
    except Failure:
        # Ctrl-C ends it too, which is no failure of the commit's.
        commands.check_for_stop()
        return False, "SwiftPM couldn't read the manifest"
    every = test_targets(manifest)
    selected = every if changed is None else selection(manifest, changed)
    message, command = plan(selected, every, SWIFTPM_ARGUMENTS, [])
    print(message, flush=True)

    passed = commands.run(command, tree) == 0
    if not selected:
        return passed, 'no test ran, and the tests ' + ('built' if passed else "didn't build")
    if not passed:
        return False, 'the tests failed'
    if selected == every:
        return True, 'every test passed'
    return True, f'the tests of {len(selected)} of {len(every)} test targets passed'


def install_tree(tree, temporary, commands):
    """Installs the toolchain as a user does, and has it run the proof programs. Returns whether all of it worked, and
    what to say of it."""
    build_folder = os.path.join(tree, '.build')
    home = os.path.join(temporary, 'rayo')
    llvm = os.path.join(build_folder, 'llvm')
    hidden_llvm = os.path.join(build_folder, 'hidden-llvm')

    # A run that was killed may have left LLVM hidden.
    put_back(llvm, hidden_llvm)
    steps = [['-m', 'unittest', 'discover', '-s', 'scripts', '-p', 'test_install_toolchain.py'],
             ['scripts/install_toolchain.py', '--prefix', home, '--build-folder', build_folder]]
    if any(commands.run([sys.executable, *step], tree) != 0 for step in steps):
        return False, 'the install failed'

    # The toolchain's `rayoc` would load the LLVM it was built against where its own were missing, so that LLVM is
    # moved where nothing looks for it.
    os.rename(llvm, hidden_llvm)
    try:
        passed = proof_programs_pass(tree, os.path.join(home, 'bin'), temporary, commands)
    finally:
        put_back(llvm, hidden_llvm)
    return passed, 'the install passed' if passed else 'the install failed'


def put_back(llvm, hidden_llvm):
    if os.path.exists(hidden_llvm):
        os.rename(hidden_llvm, llvm)


def proof_programs_pass(tree, bin_folder, temporary, commands):
    """Whether each proof program, in a debug and a release build, exits with 0, writes no error and prints the output
    beside it, with nothing but the toolchain's `bin` on the search path."""
    programs = sorted(glob.glob(os.path.join(tree, 'examples', 'v[0-9]*', '*.rayo')))
    environment = dict(os.environ, PATH=bin_folder)
    passed = bool(programs)

    # Every program runs, so one run reports each failure.
    for program in programs:
        name = os.path.relpath(program, tree)
        for build in ['debug', 'release']:
            output, errors = os.path.join(temporary, 'output'), os.path.join(temporary, 'errors')
            with open(output, 'wb') as output_file, open(errors, 'wb') as error_file:
                status = commands.run(['rayo', 'run', f'--{build}', name], tree, env=environment, stdout=output_file,
                                      stderr=error_file)
            problems = proof_run_problems(status, output, errors, os.path.splitext(program)[0] + '.out')
            print(f"{name}, {build} build: {'passed' if not problems else 'failed'}", flush=True)
            for problem in problems:
                print(f'{name}, {build} build: {problem}', file=sys.stderr)
            passed = passed and not problems
    return passed


def proof_run_problems(status, output, errors, expected):
    """What is wrong with a proof program's run, from its exit status, the files of what it wrote, and the file of the
    output it is to have."""
    with open(output, 'rb') as output_file, open(errors, 'rb') as error_file:
        printed, error_text = output_file.read(), error_file.read()
    problems = []
    if status != 0:
        problems.append(f'exited with {status}')
    if error_text:
        problems.append('wrote errors:\n' + error_text.decode('utf-8', 'replace'))
    if not os.path.exists(expected):
        problems.append('has no expected output beside it')
        return problems
    with open(expected, 'rb') as expected_file:
        if printed != expected_file.read():
            problems.append('printed other than its expected output:\n' + printed.decode('utf-8', 'replace'))
    return problems


if __name__ == '__main__':
    sys.exit(main(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), sys.argv[1:], platform.system()))
