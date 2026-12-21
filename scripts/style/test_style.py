"""Exercise the style command on complete Swift files and on a branch diff."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


COMMAND = Path(__file__).resolve().parents[1] / 'check_style.py'


class StyleTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.source = self.root / 'Example.swift'

    def check(self, *arguments):
        return subprocess.run(
            [sys.executable, str(COMMAND), *arguments], cwd=self.root, capture_output=True, text=True,
        )

    def test_reports_real_patterns_and_skips_quoted_swift_and_comments(self):
        self.source.write_text('''// enum Fake { case one, two }
let example = "guard x else { return }"
enum Choice { case a(Int, Int), b }
func show(_ value: Choice) {
    guard ready else { return }
    switch value {
    case .a(_, _), .b: print(value)
    }
}
''')
        result = self.check('.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 4, result.stdout)
        for diagnostic in ['3: enum-case', '5: guard-body', '7: switch-pattern', '7: switch-body']:
            self.assertIn(diagnostic, result.stdout)

    def test_wrapped_lists_and_blocks(self):
        self.source.write_text('''func run(
    x: (Int, Int), y: Bool
) {
    if y { print(x) }
    while y { break }
    call(
        x, y
    )
}
''')
        result = self.check('Example.swift')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 4, result.stdout)
        for diagnostic in ['2: parameters', '4: if-body', '5: loop-body', '7: arguments']:
            self.assertIn(diagnostic, result.stdout)

    def test_width_counts_characters_and_ignores_line_endings(self):
        self.source.write_bytes(('//' + 'é' * 118 + '\r\n//' + 'a' * 119 + '\n').encode())
        result = self.check('.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 1, result.stdout)
        self.assertIn('Example.swift:2: line-width', result.stdout)

    def test_audit_flags_long_bodies_and_implicit_ownership_for_review(self):
        self.source.write_text(
            'func example(_ value: Int, into output: inout Int) {\n'
            + '    // Accumulate the input.\n\n'
            + '    output += value\n' * 51
            + '}\n'
        )
        self.assertEqual(self.check('.').returncode, 0)
        result = self.check('--audit', '.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 2, result.stdout)
        self.assertIn('1: ownership — review the convention for value', result.stdout)
        self.assertIn('1: body-length', result.stdout)

    def test_subscripts_keep_plain_indices_but_methods_still_need_ownership_review(self):
        self.source.write_text('''struct Table {
    subscript(index: Int) -> Int { index }
    func lookup(_ index: Int) -> Int { self[index] }
}
''')
        result = self.check('--audit', '.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 1, result.stdout)
        self.assertIn('3: ownership', result.stdout)

    def test_branch_diff_checks_new_lines_and_new_files_only(self):
        def git(*args):
            subprocess.run(['git', *args], cwd=self.root, check=True, capture_output=True)

        git('init')
        self.source.write_text('enum Old { case x, y }\n')
        git('add', '.')
        git('-c', 'user.name=Test', '-c', 'user.email=test@example.org', 'commit', '-m', 'base')
        self.source.write_text('enum Old { case x, y }\nenum New { case a, b }\n')
        other = self.root / 'Other.swift'
        other.write_text('enum Other { case a, b }\n')
        result = self.check('--base', 'HEAD')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 2, result.stdout)
        self.assertIn('Example.swift:2:', result.stdout)
        self.assertIn('Other.swift:1:', result.stdout)

        other.unlink()
        self.source.write_text('enum Old { case x, y }\n// case a, b\n')
        self.assertEqual(self.check('--base', 'HEAD').returncode, 0)
