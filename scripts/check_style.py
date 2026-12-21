"""Check Swift source layout using the parser shipped with the active Swift toolchain."""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path


def git(*args):
    return subprocess.check_output(['git', *args], text=True)


def changes(base):
    """Map tracked files to added lines. New files are checked in full."""
    ancestor = git('merge-base', base, 'HEAD').strip()
    names = git('diff', '--name-only', '-z', '--diff-filter=ACMRT', ancestor, '--', '*.swift')
    files = {}
    for name in filter(None, names.split('\0')):
        patch = git('diff', '--no-ext-diff', '--no-color', '-U0', ancestor, '--', name)
        lines = set()
        for start, count in re.findall(r'^@@ -[\d,]+ \+(\d+)(?:,(\d+))? @@', patch, re.MULTILINE):
            lines.update(range(int(start), int(start) + int(count or 1)))
        if lines:
            files[Path(name)] = lines

    untracked = git('ls-files', '--others', '--exclude-standard', '-z', '--', '*.swift')
    for name in filter(None, untracked.split('\0')):
        files[Path(name)] = None
    return files


def inspect_files(files, audit):
    """Run the syntax visitor once for the entire selection."""
    info = json.loads(subprocess.check_output(['swift', '-print-target-info']))
    host = Path(info['paths']['runtimeResourcePath']) / 'host'
    visitor = Path(__file__).with_name('style') / 'Layout.swift'
    command = ['swift', '-I', host, '-L', host, '-Xlinker', '-rpath', '-Xlinker', host, visitor]
    if audit:
        command.append('--audit')
    return subprocess.check_output([*command, *files], text=True).splitlines()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--audit', action='store_true', help='also flag ownership and body length for human review')
    parser.add_argument('--base', help='check Swift lines added since the common ancestor with this revision')
    parser.add_argument('paths', nargs='*', type=Path)
    args = parser.parse_args()
    if bool(args.paths) == bool(args.base):
        parser.error('specify either --base REVISION or paths to audit')
    files = changes(args.base) if args.base else {}
    for path in args.paths:
        if not path.exists():
            parser.error(f'{path} does not exist')
        for file in path.rglob('*.swift') if path.is_dir() else [path]:
            files[file] = None

    failed = False
    for finding in inspect_files(sorted(files), args.audit) if files else []:
        name, line, _ = finding.rsplit(':', 2)
        selected = files[Path(name)]
        if selected is None or int(line) in selected:
            print(finding)
            failed = True
    return int(failed)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        sys.exit(2)
