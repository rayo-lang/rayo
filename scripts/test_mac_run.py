import json
import os
import signal
import subprocess
import sys
import tempfile
import unittest

from mac_run import Commands

SCRIPTS = os.path.dirname(os.path.abspath(__file__))

# Runs the script on the repository named in its first argument, as on the system named in its second.
RUN = f'''
import sys
sys.path.insert(0, {SCRIPTS!r})
from mac_run import main
sys.exit(main(sys.argv[1], sys.argv[3:], sys.argv[2]))
'''

PACKAGE = {'targets': [
    {'name': 'Syntax', 'type': 'regular', 'path': None, 'dependencies': []},
    {'name': 'Sema', 'type': 'regular', 'path': None, 'dependencies': [{'byName': ['Syntax', None]}]},
    {'name': 'SyntaxTests', 'type': 'test', 'path': None, 'dependencies': [{'byName': ['Syntax', None]}]},
    {'name': 'SemaTests', 'type': 'test', 'path': None, 'dependencies': [{'byName': ['Sema', None]}]},
]}

# What every stand-in does first: it logs its name, its arguments and what the test wants to know of its surroundings.
LOG = '''#!{python}
import json, os, signal, subprocess, sys
def log(name, **facts):
    with open({log!r}, 'a') as file:
        file.write(json.dumps(dict(facts, name=name, arguments=sys.argv[1:], directory=os.getcwd())) + '\\n')
'''

# `swift` leaves a file in the temporary folder, as the real one does. It prints the package for `dump-package`.
# Otherwise it runs the line of Python that the test gives it.
SWIFT = LOG + '''
open(os.path.join(os.environ['TMPDIR'], 'left'), 'w').close()
if sys.argv[1:] == ['--version']:
    print('Apple Swift version ' + os.environ.get('STAND_IN_RELEASE', '6.4.4') + ' (swiftlang-6.4.4.3.6)')
    sys.exit(0)
if sys.argv[-1] == 'dump-package':
    exec(os.environ.get('STAND_IN_DUMP', ''))
    print({package!r})
    sys.exit(0)
log('swift', checker=open('Sources/Sema/Checker.swift').read(), temporary=os.environ['TMPDIR'],
    variables=sorted(name for name in os.environ if name.startswith('RAYO')))
exec(os.environ.get('STAND_IN_SWIFT', ''))
'''

# `gh` answers with the head of main in the repository that stands in for GitHub's, and sets a status only on a commit
# that repository holds.
GH = LOG + '''
path = next(argument for argument in sys.argv if argument.startswith('repos/'))
def github(*arguments):
    return subprocess.run(['git', '--git-dir', {github!r}, *arguments], capture_output=True, text=True)
if path == 'repos/rayo-lang/rayo/commits/main':
    print(github('rev-parse', 'main').stdout.strip())
    sys.exit(0)
commit = path[len('repos/rayo-lang/rayo/statuses/'):]
if github('cat-file', '-e', commit).returncode != 0:
    sys.exit('gh: No commit found for SHA: ' + commit)
fields = dict(argument.split('=', 1) for argument in sys.argv if '=' in argument)
exec(os.environ.get('STAND_IN_GH', ''))
log('gh', commit=commit, fields=fields)
'''

# The install script leaves an LLVM in the build folder, as the real one does.
INSTALL = LOG + '''
build_folder = sys.argv[sys.argv.index('--build-folder') + 1]
log('install', llvm=os.path.exists(os.path.join(build_folder, 'llvm')))
os.makedirs(os.path.join(build_folder, 'llvm'), exist_ok=True)
'''

INSTALL_TEST = '''import unittest
class InstallTests(unittest.TestCase):
    def test_it(self):
        pass
'''

# The script that runs the proof programs does what the test asks of it.
PROOF = LOG + '''
log('proof', llvm=os.path.exists('.build/llvm'))
exec(os.environ.get('STAND_IN_PROOF', ''))
'''

# Has a stand-in say that it has started, and then wait for a signal.
STARTED = 'open(os.environ["STARTED"], "w").write("started"); '
WAIT = STARTED + 'signal.pause()'

# Has a stand-in wait until the test lets it go on.
ASK = 'open(os.environ["ASKED"]).read(1)'


@unittest.skipIf(os.name == 'nt', 'the stand-ins are scripts with a #! line, which Windows does not run')
class MacRunTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.directory = os.path.realpath(directory.name)
        self.repository = os.path.join(self.directory, 'package')
        self.github = os.path.join(self.directory, 'github.git')
        self.log = os.path.join(self.directory, 'log')
        self.started = os.path.join(self.directory, 'started')
        self.asked = os.path.join(self.directory, 'asked')
        for pipe in [self.started, self.asked]:
            os.mkfifo(pipe)
        self.temporary = os.path.join(self.directory, 'temporary')
        os.mkdir(self.temporary)
        self.tree = os.path.join(self.repository, '.build', 'mac-run', 'tree')
        self.environment = self.stand_in_environment()

        # GitHub's main is the package's first commit, and the change is on a branch from it.
        os.mkdir(self.repository)
        self.git('init', '-q', '-b', 'main')
        self.write('.gitignore', '.build/\n__pycache__/\n')
        self.write('.github/workflows/ci.yml', 'env:\n  SWIFT_RELEASE: "6.4"\n')
        for path in ['Package.swift', 'README.md', 'Sources/Syntax/Lexer.swift', 'Sources/Sema/Checker.swift',
                     'Tests/SemaTests/CheckerTests.swift']:
            self.write(path, f'{path}\n')
        self.write('scripts/install_toolchain.py', self.stand_in(INSTALL))
        self.write('scripts/run_proof_programs.py', self.stand_in(PROOF))
        self.write('scripts/test_install_toolchain.py', INSTALL_TEST)
        self.commit('start the package')
        subprocess.run(['git', 'init', '-q', '--bare', '-b', 'main', self.github], env=self.environment, check=True)
        self.push('main')
        self.git('checkout', '-q', '-b', 'change')

    def stand_in(self, script):
        return script.format(python=sys.executable, log=self.log, github=self.github, package=json.dumps(PACKAGE))

    def stand_in_environment(self):
        # The stand-ins come first on the search path, and git finds GitHub's repository in the test's directory.
        bin_directory = os.path.join(self.directory, 'bin')
        os.mkdir(bin_directory)
        for name, script in [('swift', SWIFT), ('gh', GH)]:
            path = os.path.join(bin_directory, name)
            with open(path, 'w', encoding='utf-8') as file:
                file.write(self.stand_in(script))
            os.chmod(path, 0o755)
        return dict(
            os.environ, PATH=bin_directory + os.pathsep + os.environ['PATH'], TMPDIR=self.temporary,
            STARTED=self.started, ASKED=self.asked, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM='1',
            GIT_CONFIG_COUNT='1',
            GIT_CONFIG_KEY_0=f'url.{self.github}.insteadOf', GIT_CONFIG_VALUE_0='https://github.com/rayo-lang/rayo',
            GIT_AUTHOR_NAME='Test', GIT_AUTHOR_EMAIL='test@test', GIT_COMMITTER_NAME='Test',
            GIT_COMMITTER_EMAIL='test@test',
        )

    def git(self, *arguments):
        run = subprocess.run(['git', *arguments], cwd=self.repository, env=self.environment, check=True,
                             stdout=subprocess.PIPE, text=True)
        return run.stdout.strip()

    def write(self, path, text='# a change\n', mode='a'):
        full = os.path.join(self.repository, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, mode, encoding='utf-8') as file:
            file.write(text)

    def commit(self, message):
        self.git('add', '-A')
        self.git('commit', '-q', '-m', message)

    def push(self, branch):
        self.git('push', '-q', '--force', self.github, f'HEAD:refs/heads/{branch}')

    def change(self, *paths):
        """Commits a change to each of the paths, pushes it, and returns the commit."""
        for path in paths:
            self.write(path)
        self.commit('change the package')
        self.push('change')
        return self.git('rev-parse', 'HEAD')

    def start(self, *arguments, system='Darwin', pass_fds=(), ignored=(), **environment):
        # What runs the tests may ignore a signal itself, as a shell has a command in the background ignore Ctrl-C.
        def set_signals():
            for number in [signal.SIGINT, signal.SIGTERM, signal.SIGHUP]:
                signal.signal(number, signal.SIG_IGN if number in ignored else signal.SIG_DFL)

        process = subprocess.Popen([sys.executable, '-c', RUN, self.repository, system, *arguments],
                                   env=dict(self.environment, **environment), stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True, pass_fds=pass_fds, start_new_session=True,
                                   preexec_fn=set_signals)
        # A test that fails partway leaves the script waiting, and this ends it.
        self.addCleanup(lambda: process.poll() is None and (process.terminate(), process.communicate()))
        return process

    def run_script(self, *arguments, **options):
        """The script's exit status, and what it wrote as errors."""
        process = self.start(*arguments, **options)
        errors = process.communicate()[1]
        return process.returncode, errors

    def start_and_wait(self, **options):
        """Starts the script, and returns once the stand-in the test told to wait has started."""
        # The script holds the pipe open too, so the read also ends where the script does before the stand-in starts.
        reader = os.open(self.started, os.O_RDONLY | os.O_NONBLOCK)
        writer = os.open(self.started, os.O_WRONLY)
        os.set_blocking(reader, True)
        process = self.start(pass_fds=[writer], **options)
        os.close(writer)
        said = os.read(reader, 7)
        os.close(reader)
        if said != b'started':
            self.fail(f'the script ended before the stand-in started: {process.communicate()[1]}')
        return process

    def let_go_on(self):
        """Has the stand-in that waits for the test go on, and is harmless where none does."""
        writer = os.open(self.asked, os.O_RDWR)
        self.addCleanup(os.close, writer)
        os.write(writer, b'x')

    def logged(self, name):
        if not os.path.exists(self.log):
            return []
        with open(self.log, encoding='utf-8') as log:
            return [entry for entry in map(json.loads, log) if entry['name'] == name]

    def statuses(self):
        """The commit, state and description of each status set, all of them under the one name."""
        entries = self.logged('gh')
        self.assertLessEqual({entry['fields']['context'] for entry in entries}, {'mac'})
        return [(entry['commit'], entry['fields']['state'], entry['fields']['description']) for entry in entries]

    def swift_runs(self):
        return [run['arguments'] for run in self.logged('swift')]

    # What a change runs, and the status that says so.

    def test_a_change_to_a_module_tests_what_depends_on_it_then_installs_and_the_status_says_so(self):
        commit = self.change('Sources/Sema/Checker.swift')

        self.assertEqual(self.run_script()[0], 0)

        self.assertEqual(self.swift_runs(), [['test', '--manifest-cache', 'none', '--filter', r'^(SemaTests)\.']])
        self.assertEqual(len(self.logged('install')), 1)
        (first, last) = self.statuses()
        self.assertEqual(first[:2], (commit, 'pending'))
        self.assertEqual(last[:2], (commit, 'success'))
        self.assertIn('the tests of 1 of 2 test targets passed; the install passed', last[2])

    def test_a_change_to_a_test_installs_nothing(self):
        self.change('Tests/SemaTests/CheckerTests.swift')

        self.assertEqual(self.run_script()[0], 0)

        self.assertEqual(self.logged('install'), [])
        self.assertIn('the tests of 1 of 2 test targets passed; no install needed', self.statuses()[-1][2])

    def test_a_change_to_the_docs_runs_nothing_and_its_status_passes_and_says_so(self):
        commit = self.change('README.md')

        self.assertEqual(self.run_script()[0], 0)

        self.assertEqual((self.logged('swift'), self.logged('install')), ([], []))
        ((status_commit, state, description),) = self.statuses()
        self.assertEqual((status_commit, state), (commit, 'success'))
        self.assertIn('No test ran', description)

    def test_a_change_to_a_script_of_the_test_jobs_only_builds_the_tests(self):
        self.change('scripts/select_tests.py')

        self.assertEqual(self.run_script()[0], 0)

        self.assertEqual(self.swift_runs(), [['build', '--manifest-cache', 'none', '--build-tests']])
        self.assertIn('no test ran, and the tests built', self.statuses()[-1][2])

    def test_a_change_to_the_install_script_alone_runs_no_test_but_installs(self):
        self.change('scripts/install_toolchain.py')

        self.assertEqual(self.run_script()[0], 0)

        self.assertEqual((self.logged('swift'), len(self.logged('install'))), ([], 1))
        self.assertIn('no test ran; the install passed', self.statuses()[-1][2])

    def test_a_commit_of_main_and_a_change_to_the_script_itself_run_everything(self):
        self.change('Sources/Sema/Checker.swift')
        self.push('main')
        commits = [self.git('rev-parse', 'HEAD'), self.change('scripts/mac_run.py')]
        for commit in commits:
            with self.subTest(commit=commit):
                self.git('checkout', '-q', commit)

                self.assertEqual(self.run_script()[0], 0)

                self.assertEqual(self.swift_runs()[-1], ['test', '--manifest-cache', 'none'])
                (status_commit, state, description) = self.statuses()[-1]
                self.assertEqual((status_commit, state), (commit, 'success'))
                self.assertIn('every test passed; the install passed', description)
        self.assertEqual(len(self.logged('install')), 2)

    def test_what_main_gained_since_the_branch_left_it_is_not_the_change(self):
        self.git('checkout', '-q', 'main')
        self.write('Sources/Syntax/Lexer.swift')
        self.commit('change main')
        self.push('main')
        self.git('checkout', '-q', 'change')
        self.change('README.md')

        self.run_script()

        self.assertEqual(self.logged('swift'), [])

    def test_a_file_moved_out_of_a_module_tests_what_depends_on_the_module(self):
        self.git('mv', 'Sources/Syntax/Lexer.swift', 'lexer.md')
        self.change()

        self.run_script()

        self.assertIn('every test passed', self.statuses()[-1][2])

    def test_the_status_names_the_swift_that_ran_and_no_release_but_cis_is_let_run(self):
        self.change('Sources/Sema/Checker.swift')

        status, errors = self.run_script(STAND_IN_RELEASE='6.5')

        self.assertEqual((status, self.statuses(), self.logged('swift')), (2, [], []))
        self.assertIn('Swift 6.5', errors)
        self.assertIn('Swift 6.4', errors)
        self.assertEqual(self.run_script()[0], 0)
        self.assertIn('Swift 6.4.4', self.statuses()[-1][2])

    def test_a_swift_release_that_ci_does_not_name_readably_stops_the_run(self):
        self.write('.github/workflows/ci.yml', 'env: {}\n', mode='w')
        self.change()

        status, errors = self.run_script()

        self.assertEqual((status, self.statuses()), (2, []))
        self.assertIn('SWIFT_RELEASE', errors)
        self.assertNotIn('Traceback', errors)

    # The tree a run tests.

    def test_a_local_change_or_an_untracked_file_is_refused_and_no_status_is_set(self):
        self.change('Sources/Sema/Checker.swift')
        for path in ['README.md', 'new.txt']:
            with self.subTest(path=path):
                self.write(path)

                status, errors = self.run_script()

                self.assertEqual(status, 2)
                self.assertIn(path, errors)
                self.assertEqual((self.statuses(), self.logged('swift')), ([], []))
                self.git('checkout', '-q', '--', '.')
                self.git('clean', '-q', '-f')

    def test_a_commit_that_github_does_not_have_is_refused_before_anything_runs(self):
        self.write('Sources/Sema/Checker.swift')
        self.commit('change the checker')

        status, errors = self.run_script()

        self.assertEqual(status, 2)
        self.assertIn('push it', errors)
        self.assertIn('No commit found', errors)
        self.assertEqual(self.logged('swift'), [])

    def test_a_change_made_while_the_run_goes_on_is_not_what_it_tests(self):
        commit = self.change('Tests/SemaTests/CheckerTests.swift')
        checker = os.path.join(self.repository, 'Sources/Sema/Checker.swift')

        self.assertEqual(self.run_script(STAND_IN_SWIFT=f'open({checker!r}, "a").write("later")')[0], 0)
        self.git('checkout', '-q', '--', '.')
        self.assertEqual(self.run_script()[0], 0)

        self.assertEqual({run['checker'] for run in self.logged('swift')}, {'Sources/Sema/Checker.swift\n'})
        self.assertEqual({run['directory'] for run in self.logged('swift')}, {self.tree})
        self.assertEqual(self.statuses()[-1][:2], (commit, 'success'))

    def test_a_later_run_keeps_the_build_and_nothing_else_of_an_earlier_one(self):
        leave = 'os.makedirs(".build", exist_ok=True); open(".build/product", "w"); open("left.pyc", "w")'
        self.write('.gitignore', '*.pyc\n')
        self.change('Sources/Sema/Checker.swift')
        self.run_script(STAND_IN_SWIFT=leave)
        self.assertTrue(os.path.exists(os.path.join(self.tree, 'left.pyc')))

        self.change('Sources/Sema/Checker.swift')
        self.run_script()

        self.assertTrue(os.path.exists(os.path.join(self.tree, '.build', 'product')))
        self.assertFalse(os.path.exists(os.path.join(self.tree, 'left.pyc')))
        self.assertEqual(self.logged('swift')[-1]['checker'].count('a change'), 2)

    def test_a_run_that_changes_the_files_it_tests_does_not_pass(self):
        self.change('Tests/SemaTests/CheckerTests.swift')

        status, errors = self.run_script(STAND_IN_SWIFT='open("Sources/Sema/Checker.swift", "a").write("more")')

        self.assertEqual(status, 1)
        self.assertIn('Sources/Sema/Checker.swift', errors)
        (_, state, description) = self.statuses()[-1]
        self.assertEqual(state, 'failure')
        self.assertIn('the run changed the files it tests', description)

    def test_the_variables_that_would_have_a_command_read_something_else_reach_none(self):
        self.change('Sources/Sema/Checker.swift')

        status = self.run_script(RAYOC='/elsewhere/rayoc', RAYO_UPDATE_SNAPSHOTS='1', GIT_DIR='/elsewhere/.git',
                                 GIT_WORK_TREE='/elsewhere', GIT_INDEX_FILE='/elsewhere/index')[0]

        self.assertEqual((status, self.logged('swift')[0]['variables']), (0, []))

    def test_a_run_leaves_the_worktrees_index_alone(self):
        # The new time has a status that takes the lock rewrite the index.
        self.change('README.md')
        os.utime(os.path.join(self.repository, 'README.md'), (0, 0))
        index = os.path.join(self.repository, '.git', 'index')
        with open(index, 'rb') as file:
            before = file.read()

        self.assertEqual(self.run_script()[0], 0)

        with open(index, 'rb') as file:
            self.assertEqual(file.read(), before)

    # Failures.

    def test_tests_that_fail_set_a_failed_status_and_the_install_still_runs(self):
        commit = self.change('Sources/Sema/Checker.swift')

        self.assertEqual(self.run_script(STAND_IN_SWIFT='sys.exit(1)')[0], 1)

        (status_commit, state, description) = self.statuses()[-1]
        self.assertEqual((status_commit, state), (commit, 'failure'))
        self.assertIn('the tests failed; the install passed', description)

    def test_a_manifest_that_swiftpm_cannot_read_fails_the_commit(self):
        self.change('Package.swift')

        self.assertEqual(self.run_script(STAND_IN_DUMP='sys.exit(1)')[0], 1)

        self.assertEqual(self.statuses()[-1][1], 'failure')
        self.assertIn("SwiftPM couldn't read the manifest", self.statuses()[-1][2])

    def test_the_install_fails_where_any_of_its_steps_does(self):
        for path in ['scripts/test_install_toolchain.py', 'scripts/install_toolchain.py',
                     'scripts/run_proof_programs.py']:
            with self.subTest(path=path):
                self.git('checkout', '-q', '--detach', 'main')
                self.write(path, 'raise SystemExit(1)\n', mode='w')
                self.commit('break the install')
                self.push('change')

                self.assertEqual(self.run_script()[0], 1)

                self.assertEqual(self.statuses()[-1][1], 'failure')
                self.assertIn('the install failed', self.statuses()[-1][2])

    # The install.

    def test_the_installed_toolchain_runs_the_proof_programs_with_the_llvm_it_was_built_against_hidden(self):
        self.change('Sources/Sema/Checker.swift')

        self.run_script()

        (install,), (proof,) = self.logged('install'), self.logged('proof')
        prefix = install['arguments'][install['arguments'].index('--prefix') + 1]
        self.assertEqual(proof['arguments'], ['--bin', os.path.join(prefix, 'bin')])
        self.assertEqual((proof['directory'], proof['llvm']), (self.tree, False))
        self.assertTrue(os.path.exists(os.path.join(self.tree, '.build', 'llvm')))

    def test_what_a_run_writes_is_in_the_worktree_or_a_temporary_folder_it_removes(self):
        self.change('Sources/Sema/Checker.swift')

        self.run_script()

        (install,) = self.logged('install')
        (swift,) = self.logged('swift')
        self.assertTrue(install['arguments'][1].startswith(self.temporary + os.sep))
        self.assertTrue(swift['temporary'].startswith(self.temporary + os.sep))
        self.assertEqual(os.listdir(self.temporary), [])
        self.assertEqual(self.git('status', '--porcelain'), '')

    # A run that is stopped, and one started while another goes on.

    def test_a_stopped_run_ends_what_it_started_puts_llvm_back_and_says_so(self):
        commit = self.change('Sources/Sema/Checker.swift')
        for number in [signal.SIGINT, signal.SIGTERM, signal.SIGHUP]:
            with self.subTest(signal=number):
                process = self.start_and_wait(STAND_IN_PROOF=WAIT)
                hidden = not os.path.exists(os.path.join(self.tree, '.build', 'llvm'))

                process.send_signal(number)
                process.communicate()

                self.assertTrue(hidden)
                self.assertEqual(process.returncode, 128 + number)
                self.assertTrue(os.path.exists(os.path.join(self.tree, '.build', 'llvm')))
                self.assertEqual(os.listdir(self.temporary), [])
                (status_commit, state, description) = self.statuses()[-1]
                self.assertEqual((status_commit, state), (commit, 'error'))
                self.assertIn('stopped', description)

    def test_a_run_after_one_that_was_killed_puts_llvm_back(self):
        self.change('Sources/Sema/Checker.swift')
        killed = self.start_and_wait(STAND_IN_PROOF='open("pid", "w").write(str(os.getpid())); ' + WAIT)
        killed.kill()
        killed.wait()

        # Git leaves its lock where it is killed.
        open(os.path.join(self.tree, '.git', 'index.lock'), 'w', encoding='utf-8').close()

        # What the killed run started still holds the worktree, until it ends.
        self.assertEqual(self.run_script()[0], 2)
        with open(os.path.join(self.tree, 'pid'), encoding='utf-8') as pid:
            os.kill(int(pid.read()), signal.SIGKILL)
        killed.communicate()

        self.assertEqual(self.run_script()[0], 0)
        self.assertEqual([install['llvm'] for install in self.logged('install')], [False, True])

    def test_a_stopped_run_ends_what_its_command_started_too(self):
        self.change('Tests/SemaTests/CheckerTests.swift')
        answer = os.path.join(self.directory, 'answer')
        os.mkfifo(answer)
        reader = os.open(answer, os.O_RDONLY | os.O_NONBLOCK)
        self.addCleanup(os.close, reader)
        helper = f'if os.fork(): signal.pause()\nanswer = open({answer!r}, "w")\n{STARTED}{ASK}\nanswer.write("alive")'
        process = self.start_and_wait(STAND_IN_SWIFT=helper)

        process.terminate()
        process.wait()
        self.let_go_on()

        # The pipe ends once nothing that could write to it is left.
        os.set_blocking(reader, True)
        self.assertEqual(os.read(reader, 5), b'')
        process.communicate()

    def test_a_helper_that_a_command_leaves_running_keeps_no_later_run_out(self):
        self.change('Tests/SemaTests/CheckerTests.swift')
        first = self.start(STAND_IN_SWIFT=f'if os.fork() == 0: os.setsid(); {ASK}')
        self.addCleanup(first.communicate)
        self.addCleanup(self.let_go_on)

        self.assertEqual(first.wait(), 0)
        self.assertEqual(self.run_script()[0], 0)

    def test_a_signal_the_run_was_started_to_ignore_does_not_stop_it(self):
        self.change('Sources/Sema/Checker.swift')
        process = self.start_and_wait(STAND_IN_SWIFT=WAIT, ignored=[signal.SIGHUP])

        process.send_signal(signal.SIGHUP)
        process.terminate()
        process.communicate()

        self.assertEqual(process.returncode, 128 + signal.SIGTERM)

    def test_ctrl_c_while_git_checks_the_commit_out_is_a_stop_too(self):
        self.change('Tests/SemaTests/CheckerTests.swift')
        self.run_script()
        hook = os.path.join(self.tree, '.git', 'hooks', 'post-checkout')
        os.makedirs(os.path.dirname(hook), exist_ok=True)
        with open(hook, 'w', encoding='utf-8') as file:
            file.write(f'#!{sys.executable}\nimport os, signal\n{WAIT}\n')
        os.chmod(hook, 0o755)
        self.change('Tests/SemaTests/CheckerTests.swift')
        process = self.start_and_wait()

        os.killpg(process.pid, signal.SIGINT)
        process.communicate()

        self.assertEqual(process.returncode, 128 + signal.SIGINT)
        self.assertEqual(self.statuses()[-1][1], 'error')

    def test_ctrl_c_while_the_result_is_set_does_not_lose_it(self):
        self.change('README.md')
        process = self.start_and_wait(STAND_IN_GH=STARTED + ASK)

        os.killpg(process.pid, signal.SIGINT)
        self.let_go_on()
        process.communicate()

        self.assertEqual([state for _, state, _ in self.statuses()], ['success'])

    @unittest.skipUnless(hasattr(os, 'waitid'), 'without waitid, no ended process can be kept unread')
    def test_a_signal_that_comes_as_a_command_ends_is_a_stop_too(self):
        commands = Commands(lock=None)
        commands.process = subprocess.Popen([sys.executable, '-c', ''], start_new_session=True)
        os.waitid(os.P_PID, commands.process.pid, os.WEXITED | os.WNOWAIT)

        commands.stop(signal.SIGTERM, None)

        commands.process.wait()
        self.assertEqual(commands.signal, signal.SIGTERM)

    def test_a_second_run_in_one_worktree_is_refused_and_sets_no_status(self):
        self.change('Sources/Sema/Checker.swift')
        first = self.start_and_wait(STAND_IN_SWIFT=WAIT)

        status, errors = self.run_script()

        self.assertEqual(status, 2)
        self.assertIn('under way', errors)
        self.assertEqual([state for _, state, _ in self.statuses()], ['pending'])
        first.terminate()
        first.communicate()

    def test_it_runs_only_on_a_mac_and_takes_no_arguments(self):
        self.change('Sources/Sema/Checker.swift')

        self.assertEqual(self.run_script(system='Linux')[0], 2)
        self.assertEqual(self.run_script('HEAD')[0], 2)
        self.assertEqual(self.statuses(), [])


if __name__ == '__main__':
    unittest.main()
