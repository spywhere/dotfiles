#!/usr/bin/env python3
"""Require the installer self-check before package and setup script commands."""

from itertools import islice
from pathlib import Path
import sys


GUARD = br'''set -e
if
  ! (command -v force_print >/dev/null 2>&1) ||
  ! (force_print 3 a b >/dev/null 2>&1) ||
  test "$(force_print 3 a b)" != "a  b";
then
  printf "Please run this script through \"install.sh\" instead"
  exit 1
fi'''
EXPECTED = tuple(line.strip(b" \t") for line in GUARD.split(b"\n"))


def has_guard(source):
    # Skip comments and blank lines, but compare tokens and quoted text as written.
    lines = (line.strip(b" \t") for line in source.split(b"\n"))
    commands = (line for line in lines if line and not line.startswith(b"#"))
    return tuple(islice(commands, len(EXPECTED))) == EXPECTED


def main(paths):
    failed = False
    for name in paths:
        try:
            source = Path(name).read_bytes()
        except OSError as error:
            print("{}: {}".format(name, error), file=sys.stderr)
            failed = True
            continue
        if not has_guard(source):
            print(
                "{}: restore the install.sh guard from docs/package.md or docs/setup.md "
                "immediately after set -e and before any other commands.".format(name),
                file=sys.stderr,
            )
            failed = True
    return int(failed)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
