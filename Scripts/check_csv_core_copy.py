#!/usr/bin/env python3
"""Checks that the CSV engine in Source/Viewer/source/CSVCore is a byte-identical copy of its source.

Usage: Scripts/check_csv_core_copy.py [--source <csv-quick-look checkout>]
The checkout may also be given in CSV_QUICK_LOOK_DIR. Without one, the comparison is skipped.
"""
import argparse
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORE = ROOT / "Source/Viewer/source/CSVCore"
FILES = ["CSVScanner.swift", "CSVDocument.swift"]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source", default=os.environ.get("CSV_QUICK_LOOK_DIR"))
    args = parser.parse_args()
    commit = (CORE / "SOURCE_COMMIT").read_text().strip()
    if not args.source:
        print(f"CSV engine copy: no csv-quick-look checkout given, comparison with {commit[:9]} skipped.")
        return 0
    failed = False
    for name in FILES:
        try:
            expected = subprocess.run(
                ["git", "-C", args.source, "show", f"{commit}:Shared/{name}"],
                check=True, capture_output=True).stdout
        except subprocess.CalledProcessError as error:
            print(f"Cannot read Shared/{name} at {commit} in {args.source}: "
                  f"{error.stderr.decode(errors='replace').strip()}", file=sys.stderr)
            return 2
        if (CORE / name).read_bytes() != expected:
            print(f"{name} differs from Shared/{name} at {commit}. Copy it again (see CSVCore/README.md).",
                  file=sys.stderr)
            failed = True
    if failed:
        return 1
    print(f"CSV engine copy: {', '.join(FILES)} match {commit[:9]}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
