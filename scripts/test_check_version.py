import contextlib
import io
import unittest

from check_version import main, tag_error
from install_toolchain import toolchain_version


class TagTests(unittest.TestCase):
    def test_a_tag_that_names_the_version_passes(self):
        self.assertIsNone(tag_error('v0.8.0', '0.8.0'))

    def test_a_tag_that_names_another_version_fails_and_says_both(self):
        for version in ['0.7.0', '0.8.0-dev', '0.8', 'v0.8.0', '']:
            with self.subTest(version=version):
                error = tag_error('v0.8.0', version)
                self.assertIn("'v0.8.0'", error)
                self.assertIn(f"'{version}'", error)

    def test_no_tag_releases_a_development_version(self):
        for tag in ['v0.8.0', 'v0.8.0-dev']:
            with self.subTest(tag=tag):
                error = tag_error(tag, '0.8.0-dev')
                self.assertIn('development', error)
                self.assertNotIn("whose tag is", error)

    def test_the_exit_code_says_whether_the_tag_matches(self):
        for arguments, code in [(['v0.8.0'], 0), (['v0.9.0'], 1), ([], 2)]:
            with self.subTest(arguments=arguments), contextlib.redirect_stderr(io.StringIO()) as errors:
                self.assertEqual(main(arguments, '0.8.0'), code)
                self.assertEqual(errors.getvalue() == '', code == 0)

    def test_the_source_tree_names_a_version(self):
        self.assertRegex(toolchain_version(), r'\A\d+\.\d+\.\d+(-dev)?\Z')


if __name__ == '__main__':
    unittest.main()
