#!/usr/bin/env python3
"""Check Das Commander's feature and test inventory before integrating upstream."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = "refs/remotes/cfanmaoli/main"
MANIFEST = "Scripts/fork-features.json"
TEST_SOURCE = re.compile(r"(?:^|/)[Tt]ests/.+(?:_UT|_IT|_Tests)\.(?:cpp|m|mm|swift)$")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True)


def paths(*args):
    return set(git(*args).split("\0")[:-1])


def fork_sources(revision):
    base = git("merge-base", UPSTREAM, revision).strip()
    return paths("diff", "--name-only", "-z", "--diff-filter=A", "--no-renames", base, revision, "--", "Source/")


def features(revision):
    return json.loads(git("show", f"{revision}:{MANIFEST}"))


def check(revision, before):
    inventory = features(revision)
    files = paths("ls-tree", "-r", "--name-only", "-z", revision, "--", "Source/")
    tests = set()
    errors = []

    for name, checks in inventory.items():
        feature_tests = set(checks.get("tests", []))
        if not feature_tests and not checks.get("manual"):
            errors.append(f"{name}: add a regression test or describe a manual check")
        for path in sorted(feature_tests):
            if path not in files:
                errors.append(f"{name}: test is missing: {path}")
            elif not TEST_SOURCE.search(path):
                errors.append(f"{name}: expected an Xcode test source: {path}")
        tests.update(feature_tests)

    for path in sorted(fork_sources(revision) - tests):
        if TEST_SOURCE.search(path):
            errors.append(f"Fork test has no feature in {MANIFEST}: {path}")

    if before:
        for path in sorted(fork_sources(before) - files):
            errors.append(f"Fork source disappeared: {path}")

        if git("ls-tree", before, "--", MANIFEST):
            for name, old_checks in features(before).items():
                if name not in inventory:
                    errors.append(f"Feature disappeared from {MANIFEST}: {name}")
                    continue
                new_checks = inventory[name]
                for path in sorted(set(old_checks.get("tests", [])) - set(new_checks.get("tests", []))):
                    errors.append(f"{name}: test was removed from {MANIFEST}: {path}")
                if old_checks.get("manual") and not new_checks.get("manual"):
                    errors.append(f"{name}: manual check was removed from {MANIFEST}")

        if tests:
            changed = paths("diff", "--name-only", "-z", before, revision, "--", *sorted(tests))
            for path in sorted(changed):
                print(f"Review changes to the registered test: {path}")

    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1

    manual = sum(bool(checks.get("manual")) for checks in inventory.values())
    print(f"Fork feature guard passed. {len(inventory)} features, {len(tests)} test files, "
          f"{manual} features with manual checks.")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rev", default="HEAD", help="commit to check (default: HEAD)")
    parser.add_argument("--before", help="Das Commander commit before the upstream merge")
    args = parser.parse_args()
    try:
        return check(args.rev, args.before)
    except (subprocess.CalledProcessError, ValueError) as error:
        print(f"Could not check the fork feature inventory: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
