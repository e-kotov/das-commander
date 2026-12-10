#!/usr/bin/env python3
"""Exercise nightly publishing with long Git history and a local stand-in for gh."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


PUBLISH = Path(__file__).resolve().with_name("publish_nightly.sh")


class PublishNightlyTest(unittest.TestCase):
    def test_long_history_publishes_notes_with_latest_sixty_commits(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")

            def git(*args):
                return subprocess.check_output(
                    ["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", *args],
                    cwd=root, env=env, text=True,
                ).strip()

            git("init", "--quiet")
            git("commit", "--quiet", "--allow-empty", "-m", "Previous nightly")
            git("tag", "nightly")
            subjects = [f"Change {number} " + "x" * 8192 for number in range(80)]
            for subject in subjects:
                git("commit", "--quiet", "--allow-empty", "-m", subject)

            (root / "dist").mkdir()
            (root / "dist" / "fixture.dmg").write_bytes(b"fixture")
            gh = root / "gh"
            gh.write_text(
                '#!/usr/bin/env bash\n'
                'case "$1 $2" in\n'
                '  "release delete"|"api -X") exit 0 ;;\n'
                '  "release create") cp "${@: -1}" published-notes.md ;;\n'
                '  *) exit 1 ;;\n'
                'esac\n',
                encoding="utf-8",
            )
            gh.chmod(0o755)
            env.update(
                PATH=f"{root}{os.pathsep}{os.environ['PATH']}",
                TMPDIR=scratch,
                SHA=git("rev-parse", "HEAD"),
                REF_NAME="main",
                GITHUB_REPOSITORY="fixture/das-commander",
            )
            result = subprocess.run([PUBLISH], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

            notes = (root / "published-notes.md").read_text(encoding="utf-8")
            changes = notes.split("## Changes since the previous nightly\n", 1)[1]
            listed_subjects = [line.removeprefix("- ").rsplit(" (", 1)[0] for line in changes.splitlines()]
            self.assertEqual(listed_subjects, subjects[-60:][::-1])


if __name__ == "__main__":
    unittest.main()
