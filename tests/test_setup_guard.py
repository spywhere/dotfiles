"""Check installer guard placement and behavior without running an installer."""

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


CHECKER = Path(__file__).resolve().parents[1] / "lib" / "check-setup-guard.py"
GUARD = br'''set -e

if
  ! (command -v force_print >/dev/null 2>&1) ||
  ! (force_print 3 a b >/dev/null 2>&1) ||
  test "$(force_print 3 a b)" != "a  b";
then
  printf "Please run this script through \"install.sh\" instead"
  exit 1
fi
'''
SHEBANG = b"#!/bin/sh\n\n"
BODY = b"printf 'script body'\n"


class SetupGuardTests(unittest.TestCase):
    def run_checker(self, *paths):
        return subprocess.run(
            [sys.executable, str(CHECKER), *map(str, paths)], capture_output=True
        )

    def test_early_guard_passes_without_rewriting_the_script(self):
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory) / "package with spaces.sh"
            content = SHEBANG + b"# Package description\n" + GUARD + BODY
            script.write_bytes(content)
            self.assertEqual(self.run_checker(script).returncode, 0)
            self.assertEqual(script.read_bytes(), content)

    def test_missing_late_commented_and_changed_guards_fail(self):
        candidates = {
            "missing": b"set -e\n" + BODY,
            "late": b"set -e\n" + BODY + GUARD[len(b"set -e\n"):],
            "commented": b"set -e\n" + b"\n".join(
                b"# " + line for line in GUARD.splitlines()[1:]
            ) + b"\n" + BODY,
            "wrong-output": GUARD.replace(b'"a  b"', b'"a b"') + BODY,
            "no-status-check": GUARD.replace(b"  ! (force_print 3 a b >/dev/null 2>&1) ||\n", b""),
            "wrong-exit-status": GUARD.replace(b"exit 1", b"exit 0") + BODY,
        }
        with tempfile.TemporaryDirectory() as directory:
            scripts = []
            for name, source in candidates.items():
                script = Path(directory) / (name + ".sh")
                script.write_bytes(SHEBANG + source)
                scripts.append(script)
            result = self.run_checker(*scripts)
            self.assertEqual(result.returncode, 1)
            for script in scripts:
                self.assertIn(str(script).encode(), result.stderr)
            self.assertIn(b"immediately after set -e", result.stderr)
            for script in scripts:
                script.write_bytes(SHEBANG + GUARD + BODY)
            self.assertEqual(self.run_checker(*scripts).returncode, 0)

    def test_guard_runs_before_the_body_and_checks_status_and_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "script.sh"
            helper = root / "force_print"
            script.write_bytes(SHEBANG + GUARD + BODY)
            for implementation, expected in (
                (None, 1),
                (b"printf 'a  b'; exit 1", 1),
                (b"printf 'a b'", 1),
                (b"printf 'a  b'", 0),
            ):
                with self.subTest(implementation=implementation):
                    if implementation is not None:
                        helper.write_bytes(SHEBANG + implementation + b"\n")
                        helper.chmod(0o755)
                    result = subprocess.run(
                        ["/bin/sh", str(script)], env={"PATH": str(root)}, capture_output=True
                    )
                    self.assertEqual(result.returncode, expected)
                    if expected:
                        self.assertEqual(
                            result.stdout, b'Please run this script through "install.sh" instead'
                        )
                    else:
                        self.assertEqual(result.stdout, b"script body")


if __name__ == "__main__":
    unittest.main()
