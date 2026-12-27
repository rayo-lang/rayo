"""Checks that a release's tag names the version that its commit builds, which `Sources/RayoCLI/VERSION` holds.

    python3 scripts/check_version.py v0.8.0
"""

import sys

from install_toolchain import toolchain_version


def tag_error(tag, version):
    """Why `tag` can't mark a commit that builds `version` as a release, or None where it can."""
    if version.endswith('-dev'):
        return (f"the tag '{tag}' marks a commit that builds '{version}', a development version, which no tag releases"
                '; set Sources/RayoCLI/VERSION to the release first')
    if tag != f'v{version}':
        return f"the tag '{tag}' doesn't match the version '{version}', whose tag is 'v{version}'"
    return None


def main(arguments, version):
    if len(arguments) != 1:
        print('usage: check_version.py <tag>', file=sys.stderr)
        return 2

    # Say what is wrong with the tag, where anything is.
    error = tag_error(arguments[0], version)
    if error is not None:
        print(f'check_version.py: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:], toolchain_version()))
