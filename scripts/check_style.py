"""Check Swift source layout using the parser shipped with the active Swift toolchain."""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path


def git(*args):
    return subprocess.check_output(['git', *args], text=True)


def tracked_paths(ancestor):
    """Keep the old and new names together so Git can recognize moved lines."""
    fields = git('diff', '-M', '--name-status', '-z', '--diff-filter=AMRT', ancestor, '--', '*.swift')
    names = iter(fields.split('\0')[:-1])
    for status in names:
        yield (next(names), next(names)) if status.startswith('R') else (next(names),)


def added_lines(patch):
    """Collect the destination line numbers in zero-context hunks."""
    lines = set()
    for start, count in re.findall(r'^@@ -[\d,]+ \+(\d+)(?:,(\d+))? @@', patch, re.MULTILINE):
        lines.update(range(int(start), int(start) + int(count or 1)))
    return lines


def changes(base):
    # Select added lines from each tracked Swift file.
    ancestor = git('merge-base', base, 'HEAD').strip()
    files = {}
    for paths in tracked_paths(ancestor):
        patch = git('--literal-pathspecs', 'diff', '-M', '--no-ext-diff', '--no-color', '-U0', ancestor, '--', *paths)
        lines = added_lines(patch)
        if lines:
            files[Path(paths[-1])] = lines

    # Untracked files have no earlier version to compare.
    untracked = git('ls-files', '--others', '--exclude-standard', '-z', '--', '*.swift')
    for name in filter(None, untracked.split('\0')):
        files[Path(name)] = None
    return files


def inspect_files(files, audit):
    """Run the syntax visitor once for the entire selection."""
    # Locate the parser bundled with this Swift installation.
    info = json.loads(subprocess.check_output(['swift', '-print-target-info']))
    host = Path(info['paths']['runtimeResourcePath']) / 'host'

    # Run the visitor once for all selected files.
    visitor = Path(__file__).with_name('style') / 'Layout.swift'
    command = ['swift', '-I', host, '-L', host, '-Xlinker', '-rpath', '-Xlinker', host, visitor]
    if audit:
        command.append('--audit')
    return subprocess.check_output([*command, *files], text=True).splitlines()


def selection():
    # Select one source of paths.
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--audit', action='store_true', help='also flag ownership and body length for human review')
    parser.add_argument('--base', help='check Swift lines added since the common ancestor with this revision')
    parser.add_argument('paths', nargs='*', type=Path)
    args = parser.parse_args()
    if bool(args.paths) == bool(args.base):
        parser.error('specify either --base REVISION or paths to audit')
    if args.base:
        return changes(args.base), args.audit

    # Explicit paths select entire files.
    files = {}
    for path in args.paths:
        if not path.exists():
            parser.error(f'{path} does not exist')
        for file in path.rglob('*.swift') if path.is_dir() else [path]:
            files[file] = None

    return files, args.audit


def selected_findings(files, audit):
    for finding in inspect_files(sorted(files), audit):
        name, line, _ = finding.rsplit(':', 2)
        selected = files[Path(name)]
        if selected is None or int(line) in selected:
            yield finding


def main():
    # Avoid starting Swift for an empty diff.
    files, audit = selection()
    if not files:
        return 0

    # Report all violations before signalling failure.
    findings = list(selected_findings(files, audit))
    for finding in findings:
        print(finding)
    return int(bool(findings))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        sys.exit(2)
