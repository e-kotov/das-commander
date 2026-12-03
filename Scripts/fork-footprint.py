#!/usr/bin/env python3
"""Check or report Das Commander's changes to files inherited from its direct parent."""

import argparse
import json
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = "refs/remotes/cfanmaoli/main"
BUDGET = ROOT / "Scripts/fork-footprint-budget.json"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True)


def footprint(revision):
    base = git("merge-base", UPSTREAM, revision).strip()
    rows = git("diff", "--numstat", "-z", "--no-renames", "--diff-filter=MDT", base, revision, "--", "Source/")
    counts = {}
    for row in rows.split("\0")[:-1]:
        added, removed, path = row.split("\t", 2)
        counts[path] = 1 if added == "-" else int(added) + int(removed)
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--report", action="store_true", help="list inherited files by number of changed lines")
    mode.add_argument("--write", action="store_true", help="record a reviewed budget from the selected revision")
    parser.add_argument("--rev", default="HEAD", help="revision to measure (default: HEAD)")
    args = parser.parse_args()
    counts = footprint(args.rev)
    summary = f"{sum(counts.values())} changed lines in {len(counts)} inherited source files"
    if args.report:
        for path, count in sorted(counts.items(), key=lambda entry: (-entry[1], entry[0])):
            print(f"{count:5}  {path}")
        print(summary)
        return 0
    if args.write:
        BUDGET.write_text(json.dumps(counts, indent=2, sort_keys=True) + "\n")
        print(f"Recorded {summary}")
        return 0

    budget = json.loads(BUDGET.read_text())
    failures = []
    for path in sorted(counts.keys() | budget.keys()):
        count, limit = counts.get(path, 0), budget.get(path, 0)
        if (path in counts and path not in budget) or count > limit:
            failures.append(f"{path}: {count} changed lines (budget {limit})")
        elif path not in counts:
            failures.append(f"{path}: inherited-file change disappeared (budget {limit})")
    if failures:
        print("Review changes to the fork's upstream integrations:")
        print("\n".join(failures))
        return 1

    print(f"Fork footprint passed. {summary}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
