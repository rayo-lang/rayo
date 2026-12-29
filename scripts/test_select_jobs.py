import contextlib
import io
import unittest

from select_jobs import main, needs_code_jobs, needs_install


class SelectJobsTests(unittest.TestCase):
    def test_a_path_that_a_test_reads_needs_the_code_jobs(self):
        for path in ['Sources/RayoSema/Checker.swift', 'Tests/RayoSemaTests/A.swift', 'Package.swift',
                     'examples/v0.1/hello.rayo', '.github/workflows/ci.yml']:
            with self.subTest(path=path):
                self.assertTrue(needs_code_jobs(['README.md', path]))

    def test_the_scripts_that_the_code_jobs_run_need_them(self):
        for path in ['scripts/select_tests.py', 'scripts/run_affected_tests.py', 'scripts/check_imports.py',
                     'scripts/check_style.py', 'scripts/style/rules.py']:
            with self.subTest(path=path):
                self.assertTrue(needs_code_jobs([path]))

    def test_the_docs_and_the_other_scripts_need_no_code_job(self):
        self.assertFalse(needs_code_jobs(['README.md', 'docs/spec/README.md', 'scripts/check_docs.py',
                                          'scripts/select_jobs.py', 'scripts/test_select_tests.py',
                                          'examples/README.md']))
        self.assertFalse(needs_code_jobs([]))

    def test_a_path_that_the_install_reads_needs_the_install(self):
        for path in ['Sources/rayo/main.swift', 'examples/v0.1/hello.out', 'Package.swift', 'Package.resolved',
                     'llvm-release.json', '.gitattributes', 'scripts/install_toolchain.py',
                     'scripts/test_install_toolchain.py', 'scripts/run_proof_programs.py', '.github/workflows/ci.yml',
                     '.github/actions/install-toolchain/action.yml']:
            with self.subTest(path=path):
                self.assertTrue(needs_install(['README.md', path]))

    def test_the_tests_and_the_docs_need_no_install(self):
        self.assertFalse(needs_install(['Tests/RayoSemaTests/A.swift', 'README.md', 'scripts/select_tests.py',
                                        '.github/workflows/release.yml', 'examples/README.md']))
        self.assertFalse(needs_install([]))


class SelectJobsMainTests(unittest.TestCase):
    def run_main(self, arguments, standard_input):
        output, errors = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            status = main(arguments, io.StringIO(standard_input))
        return status, output.getvalue(), errors.getvalue()

    def test_what_the_changed_paths_need_is_written_as_the_outputs_of_a_ci_step(self):
        for changed, output in [
            ('README.md\nSources/rayo/main.swift\n', 'code=true\ninstall=true\n'),
            ('Tests/RayoSemaTests/A.swift\n', 'code=true\ninstall=false\n'),
            ('scripts/install_toolchain.py\n', 'code=false\ninstall=true\n'),
            ('\n', 'code=false\ninstall=false\n'),
        ]:
            with self.subTest(changed=changed):
                self.assertEqual(self.run_main([], changed), (0, output, ''))

    def test_any_argument_is_a_misuse(self):
        status, output, errors = self.run_main(['paths'], '')

        self.assertEqual((status, output), (2, ''))
        self.assertIn('usage: select_jobs.py', errors)


if __name__ == '__main__':
    unittest.main()
