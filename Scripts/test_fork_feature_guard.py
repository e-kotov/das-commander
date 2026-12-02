#!/usr/bin/env python3
"""Exercise the feature guard on valid and broken Xcode test wiring."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


GUARD = Path(__file__).with_name("fork-feature-guard.py")
DIRECT = "Source/Example/tests/Direct_UnitTests.cpp"
INCLUDED = "Source/Example/tests/Included_UT.cpp"
UNITY = "Source/Example/tests/_ExampleUT.cpp"
PROJECT = "Source/Example/Example.xcodeproj/project.pbxproj"
DIRECT_BUILD_FILE = "000000000000000000000007"
PROJECT_CONTENTS = f"""// !$*UTF8*$!
{{
	objects = {{
		000000000000000000000001 = {{isa = PBXProject; targets = (000000000000000000000002,); }};
		000000000000000000000002 = {{
			isa = PBXNativeTarget;
			name = ExampleUT;
			buildPhases = (000000000000000000000003,);
		}};
		000000000000000000000003 = {{
			isa = PBXSourcesBuildPhase;
			files = (
				{DIRECT_BUILD_FILE} /* Direct in Sources */,
				000000000000000000000008 /* Unity in Sources */,
			);
		}};
		000000000000000000000004 = {{
			isa = PBXGroup;
			path = tests;
			sourceTree = SOURCE_ROOT;
			children = (000000000000000000000005,);
		}};
		000000000000000000000005 = {{isa = PBXFileReference; path = Direct_UnitTests.cpp; sourceTree = "<group>"; }};
		000000000000000000000006 = {{isa = PBXFileReference; path = tests/_ExampleUT.cpp; sourceTree = SOURCE_ROOT; }};
		{DIRECT_BUILD_FILE} = {{isa = PBXBuildFile; fileRef = 000000000000000000000005; }};
		000000000000000000000008 = {{isa = PBXBuildFile; fileRef = 000000000000000000000006; }};
	}};
	rootObject = 000000000000000000000001;
}}
"""


class FeatureGuardTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.git("init", "--quiet")
        self.git("commit", "--allow-empty", "-m", "Upstream base")
        self.git("update-ref", "refs/remotes/cfanmaoli/main", "HEAD")

        self.write(DIRECT, "")
        self.write(INCLUDED, "")
        self.write(UNITY, '#include "Included_UT.cpp"\n')
        self.write(PROJECT, PROJECT_CONTENTS)
        self.write("Scripts/fork-features.json", json.dumps({"Example": {"tests": [DIRECT, INCLUDED]}}))
        shutil.copyfile(GUARD, self.root / "Scripts/fork-feature-guard.py")
        self.commit("Register both tests")

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
             "-c", "core.hooksPath=/dev/null", *args],
            cwd=self.root,
        )

    def write(self, name, contents):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents, encoding="utf-8")

    def commit(self, message):
        self.git("add", "Source", "Scripts")
        self.git("commit", "-m", message)

    def guard(self, *args):
        return subprocess.run(
            [sys.executable, "Scripts/fork-feature-guard.py", *args],
            cwd=self.root, capture_output=True, text=True,
        )

    def test_both_wiring_styles_and_unit_tests_suffix(self):
        result = self.guard()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_removal_from_sources_with_build_file_still_present(self):
        self.write(PROJECT, PROJECT_CONTENTS.replace(f"{DIRECT_BUILD_FILE} /* Direct in Sources */,", ""))
        self.commit("Drop only the Sources membership")
        result = self.guard("--before", "HEAD^")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"test is not compiled by an Xcode test target: {DIRECT}", result.stderr)

    def test_commented_out_include_with_test_source_still_present(self):
        self.write(UNITY, '/*\n#include "Included_UT.cpp"\n*/\n')
        self.commit("Disable the unity include")
        result = self.guard("--before", "HEAD^")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"test is not compiled by an Xcode test target: {INCLUDED}", result.stderr)


if __name__ == "__main__":
    unittest.main()
