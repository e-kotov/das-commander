#!/usr/bin/env python3
"""Check Das Commander's feature and test inventory before integrating upstream."""

import argparse
import json
from pathlib import Path, PurePosixPath
import posixpath
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = "refs/remotes/cfanmaoli/main"
MANIFEST = "Scripts/fork-features.json"
TEST_SOURCE = re.compile(r"(?:^|/)[Tt]ests/.+(?:_UT|_IT|_Tests|_UnitTests|_IntegrationTests)\.(?:cpp|m|mm|swift)$")
PBX_ID = r"[0-9A-Fa-f]{24}"
PBX_OBJECT = re.compile(
    rf"^\t\t({PBX_ID})[ \t]*=[ \t]*\{{(?:([^\n]*)\}};[ \t]*$|\n(.*?)^\t\t\}};[ \t]*$)",
    re.MULTILINE | re.DOTALL,
)
BLOCK_COMMENT = re.compile(r"/\*.*?\*/", re.DOTALL)
UNITY_SOURCE = re.compile(r"_.+(?:UT|IT)\.(?:cpp|m|mm)$")
INCLUDE = re.compile(r'^[ \t]*#[ \t]*include[ \t]+"([^"\n]+)"', re.MULTILINE)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True)


def paths(*args):
    return set(git(*args).split("\0")[:-1])


def fork_sources(revision):
    base = git("merge-base", UPSTREAM, revision).strip()
    return paths("diff", "--name-only", "-z", "--diff-filter=A", "--no-renames", base, revision, "--", "Source/")


def features(revision):
    return json.loads(git("show", f"{revision}:{MANIFEST}"))


def pbx_field(record, name):
    match = re.search(rf"\b{name}\s*=\s*([^;]+);", record)
    return match[1].strip().strip('"') if match else ""


def compiled_tests(revision, module, files):
    source_root = PurePosixPath("Source", module)
    project = str(source_root / f"{module}.xcodeproj/project.pbxproj")
    if project not in files:
        return set()

    # Follow the object IDs in the checked-in Xcode format. A file reference
    # or a build-file record alone can survive after removal from Sources.
    contents = BLOCK_COMMENT.sub("", git("show", f"{revision}:{project}"))
    objects = {key: single or multi for key, single, multi in PBX_OBJECT.findall(contents)}
    kinds = {key: pbx_field(record, "isa") for key, record in objects.items()}

    def references(key, field):
        return re.findall(PBX_ID, pbx_field(objects[key], field))

    groups = {
        child: key
        for key, kind in kinds.items()
        if kind == "PBXGroup"
        for child in references(key, "children")
    }

    def source_path(key):
        record = objects[key]
        tree = pbx_field(record, "sourceTree")
        path = pbx_field(record, "path")
        if tree == "SOURCE_ROOT":
            return source_root / path
        if tree == "<group>":
            parent = source_path(groups[key]) if key in groups else source_root
            return parent / path if parent is not None else None
        return None

    compiled = set()
    targets = [
        target
        for key, kind in kinds.items()
        if kind == "PBXProject"
        for target in references(key, "targets")
        if kinds.get(target) == "PBXNativeTarget" and pbx_field(objects[target], "name").endswith(("UT", "IT"))
    ]
    for target in targets:
        for phase in references(target, "buildPhases"):
            if kinds.get(phase) != "PBXSourcesBuildPhase":
                continue
            for build_file in references(phase, "files"):
                if kinds.get(build_file) != "PBXBuildFile":
                    continue
                file_ref = pbx_field(objects[build_file], "fileRef")
                if kinds.get(file_ref) != "PBXFileReference":
                    continue
                path = source_path(file_ref)
                if str(path) not in files:
                    continue
                compiled.add(str(path))
                if UNITY_SOURCE.fullmatch(path.name):
                    source = BLOCK_COMMENT.sub("", git("show", f"{revision}:{path}"))
                    compiled.update(posixpath.normpath(path.parent / included) for included in INCLUDE.findall(source))
    return compiled


def check(revision, before):
    inventory = features(revision)
    files = paths("ls-tree", "-r", "--name-only", "-z", revision, "--", "Source/")
    tests = set()
    errors = []
    modules = {
        PurePosixPath(path).parts[1]
        for checks in inventory.values()
        for path in checks.get("tests", [])
        if path in files and TEST_SOURCE.search(path)
    }
    compiled = set()
    for module in sorted(modules):
        compiled.update(compiled_tests(revision, module, files))

    for name, checks in inventory.items():
        feature_tests = set(checks.get("tests", []))
        if not feature_tests and not checks.get("manual"):
            errors.append(f"{name}: add a regression test or describe a manual check")
        for path in sorted(feature_tests):
            if path not in files:
                errors.append(f"{name}: test is missing: {path}")
            elif not TEST_SOURCE.search(path):
                errors.append(f"{name}: expected an Xcode test source: {path}")
            elif path not in compiled:
                errors.append(f"{name}: test is not compiled by an Xcode test target: {path}")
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
