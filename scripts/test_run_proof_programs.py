import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

from run_proof_programs import main

# A stand-in for `rayo`: it logs its arguments, its environment and its folder, prints the output that stands beside
# the program, and then runs the line of Python that the test gives it.
RAYO = '''#!{python}
import json, os, sys
with open({log!r}, 'a') as log:
    log.write(json.dumps([sys.argv[1:], dict(os.environ), os.getcwd()]) + '\\n')
expected = sys.argv[-1].replace('.rayo', '.out')
print(open(expected).read() if os.path.exists(expected) else '', end='', flush=True)
{then}
'''

HELLO, LOOPS = os.path.join('examples', 'v0.1', 'hello.rayo'), os.path.join('examples', 'v0.12', 'loops.rayo')


@unittest.skipIf(os.name == 'nt', "the stand-in for rayo is a script with a #! line, which Windows doesn't run")
class RunProofProgramsTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = os.path.realpath(directory.name)
        self.bin = os.path.join(self.root, 'toolchain', 'bin')
        self.log = os.path.join(self.root, 'log')
        for program in [HELLO, LOOPS, os.path.join('examples', 'other', 'whole-language.rayo')]:
            self.write(program, 'the program\n')
            self.write(program.replace('.rayo', '.out'), f'{program} ran\n')

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w', encoding='utf-8') as file:
            file.write(text)
        return full

    def run_script(self, then='', **variables):
        rayo = self.write(os.path.join(self.bin, 'rayo'), RAYO.format(python=sys.executable, log=self.log, then=then))
        os.chmod(rayo, 0o755)
        environment = {name: value for name, value in os.environ.items() if name != 'GITHUB_ACTIONS'}
        environment.update(variables)
        output, errors = io.StringIO(), io.StringIO()
        with mock.patch.dict(os.environ, environment, clear=True), contextlib.redirect_stdout(output), \
                contextlib.redirect_stderr(errors):
            status = main(self.root, ['--bin', self.bin])
        return status, output.getvalue(), errors.getvalue()

    def runs(self):
        with open(self.log, encoding='utf-8') as log:
            return [json.loads(line) for line in log]

    def test_it_runs_each_versions_program_in_both_builds_with_the_toolchain_alone_on_the_search_path(self):
        status, output, errors = self.run_script()

        self.assertEqual((status, errors), (0, ''))
        self.assertEqual([(arguments, environment['PATH'], folder) for arguments, environment, folder in self.runs()],
                         [(['run', build, program], self.bin, self.root)
                          for program in [HELLO, LOOPS] for build in ['--debug', '--release']])
        self.assertEqual(output.count('passed'), 4)

    def test_no_variable_stands_in_for_a_part_the_toolchain_lacks(self):
        foreign = dict.fromkeys(['SDKROOT', 'CPATH', 'C_INCLUDE_PATH', 'LIBRARY_PATH', 'COMPILER_PATH',
                                 'LD_LIBRARY_PATH', 'DYLD_LIBRARY_PATH', 'DYLD_FALLBACK_LIBRARY_PATH', 'RAYOC'],
                                '/elsewhere')

        self.assertEqual(self.run_script(KEPT='kept', **foreign)[0], 0)

        for _, environment, _ in self.runs():
            self.assertEqual(environment['KEPT'], 'kept')
            self.assertEqual(foreign.keys() & environment.keys(), set())

    def test_a_run_that_goes_wrong_in_any_way_fails_and_the_others_still_run(self):
        for then, said in [('print("more")', '+more'), ('print("a warning", file=sys.stderr)', 'a warning'),
                           ('sys.exit(3)', 'exited with 3')]:
            with self.subTest(then=then):
                wrong = f'if "--debug" in sys.argv and "hello" in sys.argv[-1]: {then}'

                status, output, errors = self.run_script(wrong)

                self.assertEqual((status, output.count('passed')), (1, 3))
                self.assertIn(f'{HELLO}: its debug build', errors)
                self.assertIn(said, errors)
                self.assertNotIn(LOOPS, errors)

    def test_a_program_with_no_expected_output_fails(self):
        os.remove(os.path.join(self.root, LOOPS.replace('.rayo', '.out')))

        status, _, errors = self.run_script()

        self.assertEqual(status, 1)
        self.assertIn(f'{LOOPS}: its debug build has no expected output', errors)

    def test_a_folder_that_holds_no_rayo_is_a_failure_in_the_scripts_own_words(self):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            status = main(self.root, ['--bin', self.root])

        self.assertEqual((status, errors.getvalue()), (1, f"run_proof_programs.py: {self.root} holds no 'rayo'\n"))

    def test_no_program_to_run_is_a_failure(self):
        os.rename(os.path.join(self.root, 'examples'), os.path.join(self.root, 'moved'))

        status, _, errors = self.run_script()

        self.assertEqual(status, 1)
        self.assertIn('no proof program', errors)

    def test_github_shows_each_failure_beside_its_program(self):
        errors = self.run_script('sys.exit(3)', GITHUB_ACTIONS='true')[2]

        self.assertIn(f'::error file={HELLO}::{HELLO}: its debug build exited with 3\n', errors)


if __name__ == '__main__':
    unittest.main()
