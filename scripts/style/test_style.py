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
        # Mix real syntax with examples in comments and strings.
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

        # Expect only the violations in executable code.
        result = self.check('.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 4, result.stdout)
        for diagnostic in ['3: enum-case', '5: guard-body', '7: switch-pattern', '7: switch-body']:
            self.assertIn(diagnostic, result.stdout)

    def test_two_or_three_simple_cases_can_share_a_line(self):
        # Group short names and keep each body below its label.
        self.source.write_text('''switch status {
case .waiting, .running:
    break
case .finished, .cancelled, .failed:
    break
}
''')

        # Both labels fit the compact form.
        result = self.check('.')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_long_and_complex_switch_labels_require_separate_patterns(self):
        # Mix invalid groups with correctly wrapped alternatives.
        self.source.write_text('''switch status {
case .a, .b, .c, .d:
    break
case .a, .b(_):
    break
case .a(let x), .b(let x):
    print(x)
case .a, .b where ready:
    break
case .a,
    .b,
    .c,
    .d:
    break
case .a(_),
    .b(_):
    break
}
''')

        # Only the first four labels need to wrap.
        result = self.check('.')
        self.assertEqual(result.returncode, 1, result.stderr)
        lines = {int(line.split(':')[1]) for line in result.stdout.splitlines() if 'switch-pattern' in line}
        self.assertEqual(lines, {2, 4, 6, 8}, result.stdout)

    def test_computed_members_are_not_plain_case_names(self):
        # Match integer values computed from string literals.
        self.source.write_text('''switch number {
case "a".count, "ab".count:
    break
default:
    break
}
''')

        # A member access with a receiver still requires a separate line.
        result = self.check('.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn('2: switch-pattern', result.stdout)

    def test_compact_switch_labels_respect_the_line_limit(self):
        # Put one label exactly at the width limit and the next one just over it.
        label = 'case .a, .' + 'b' * 109 + ':'
        self.source.write_text(f'switch value {{\n{label}\n    break\n {label}\n    break\n}}\n')

        # Only the wider label needs a diagnostic.
        result = self.check('.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 1, result.stdout)
        self.assertIn('4: line-width', result.stdout)

    def test_wrapped_lists_and_blocks(self):
        # Wrap calls and declarations while keeping several items together.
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

        # Check the list and body diagnostics.
        result = self.check('Example.swift')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 4, result.stdout)
        for diagnostic in ['2: parameters', '4: if-body', '5: loop-body', '7: arguments']:
            self.assertIn(diagnostic, result.stdout)

    def test_width_counts_characters_and_ignores_line_endings(self):
        # Put a multibyte line at the limit and an ASCII line over it.
        self.source.write_bytes(('//' + 'é' * 118 + '\r\n//' + 'a' * 119 + '\n').encode())

        # Only the second line exceeds the limit.
        result = self.check('.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 1, result.stdout)
        self.assertIn('Example.swift:2: line-width', result.stdout)

    def test_audit_flags_long_bodies_and_implicit_ownership_for_review(self):
        # Build a long body with one implicit parameter convention.
        self.source.write_text(
            'func example(_ value: Int, into output: inout Int) {\n'
            + '    // Accumulate the input.\n\n'
            + '    output += value\n' * 51
            + '}\n'
        )

        # Compare the default layout checks with the optional audit.
        self.assertEqual(self.check('.').returncode, 0)
        result = self.check('--audit', '.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 2, result.stdout)
        self.assertIn('1: ownership — review the convention for value', result.stdout)
        self.assertIn('1: body-length', result.stdout)

    def test_subscripts_keep_plain_indices_but_methods_still_need_ownership_review(self):
        # Use an implicit convention in both a subscript and a method.
        self.source.write_text('''struct Table {
    subscript(index: Int) -> Int { index }
    func lookup(_ index: Int) -> Int { self[index] }
}
''')

        # Only the method accepts an ownership modifier.
        result = self.check('--audit', '.')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 1, result.stdout)
        self.assertIn('3: ownership', result.stdout)

    def git(self, *args):
        subprocess.run(['git', *args], cwd=self.root, check=True, capture_output=True)

    def commit_source(self, text):
        self.git('init')
        self.source.write_text(text)
        self.git('add', '.')
        self.git('-c', 'user.name=Test', '-c', 'user.email=test@example.org', 'commit', '-m', 'base')

    def test_rename_skips_existing_violations(self):
        # Move a tracked file without changing its contents.
        self.commit_source('enum Old { case x, y }\n')
        self.git('mv', 'Example.swift', 'New Name.swift')

        # The move adds no lines to check.
        result = self.check('--base', 'HEAD')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_rename_checks_only_the_edited_line(self):
        # Preserve enough of the original file for Git to recognize a rename.
        original = 'enum Old { case x, y }\nlet unchanged = 1\n'
        self.commit_source(original + 'let old = 0\n')
        self.git('mv', 'Example.swift', 'New Name.swift')
        (self.root / 'New Name.swift').write_text(original + 'enum New { case a, b }\n')

        # Only the third line introduces a violation.
        result = self.check('--base', 'HEAD')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 1, result.stdout)
        self.assertIn('New Name.swift:3:', result.stdout)

    def test_branch_diff_checks_new_lines_and_new_files_only(self):
        # Change an existing file and add an untracked file.
        self.commit_source('enum Old { case x, y }\n')
        self.source.write_text('enum Old { case x, y }\nenum New { case a, b }\n')
        other = self.root / 'Other.swift'
        other.write_text('enum Other { case a, b }\n')

        # Report the added line and the untracked file.
        result = self.check('--base', 'HEAD')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 2, result.stdout)
        self.assertIn('Example.swift:2:', result.stdout)
        self.assertIn('Other.swift:1:', result.stdout)

        # Keep the original violation and remove the two new ones.
        other.unlink()
        self.source.write_text('enum Old { case x, y }\n// case a, b\n')
        self.assertEqual(self.check('--base', 'HEAD').returncode, 0)
