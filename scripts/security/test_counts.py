"""Regression checks for the public summary, using synthetic data only."""
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from counts import codeql, dependency_types, scope


class ReportTests(unittest.TestCase):
    def test_sources(self):
        for path in ["ios/CareLoop/X.swift", "ios/Shared/X.swift", "ios/PlannerWidgets/X.swift", "src/file.js"]:
            self.assertEqual(scope(path), "product")
        self.assertEqual(scope("ios/CareLoopUITests/Test.swift"), "tests")
        self.assertEqual(scope("test/file.js"), "tests")
        self.assertEqual(scope("scripts/file.js"), "tooling")
        self.assertEqual(scope(""), "other")

    def test_unique_packages_and_precedence(self):
        lock = {"packages": {"": {"dependencies": {"a": "1"}},
                             "node_modules/a": {"version": "1"},
                             "node_modules/b/node_modules/a": {"version": "1", "dev": True},
                             "node_modules/@demo/b": {"version": "2"},
                             "node_modules/c": {"version": "3", "dev": True}}}
        pairs = {("a", "1"), ("@demo/b", "2"), ("c", "3"), ("missing", "4")}
        self.assertEqual(dependency_types(lock, pairs),
                         {"direct": 1, "transitive": 1, "development": 1, "other": 1})

    def test_sarif_does_not_print_raw_data(self):
        with tempfile.TemporaryDirectory() as root:
            with self.assertRaises(ValueError):
                codeql(root)
            hit = {"message": {"text": "private"}, "locations": [
                {"physicalLocation": {"artifactLocation": {"index": 0}}}]}
            run = {"tool": {"driver": {"name": "CodeQL"}}, "results": [{**hit, "ruleId": "js/insufficient-password-hash"}, {"ruleId": "private"}],
                   "artifacts": [{"location": {"uri": "src/private.js"}}]}
            Path(root, "test.sarif").write_text(json.dumps({"runs": [run]}))
            buf = io.StringIO()
            with redirect_stdout(buf):
                codeql(root)
            self.assertIn("1 product", buf.getvalue())
            self.assertIn("1 other", buf.getvalue())
            self.assertIn("0 rate limiting, 1 password hashing, 1 other", buf.getvalue())
            self.assertIn("review=2", buf.getvalue())
            self.assertNotIn("private", buf.getvalue())


if __name__ == "__main__":
    unittest.main()
