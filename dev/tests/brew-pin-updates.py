#!/usr/bin/env python3
"""Regression tests for Homebrew version age and advisory policy."""

from datetime import datetime, timedelta, timezone
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("update_brew_pins", ROOT / "dev/scripts/update-brew-pins.py")
updates = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updates)
spec = importlib.util.spec_from_file_location("apply_brew_candidate", ROOT / "dev/scripts/apply-brew-pin-candidate.py")
candidate_validation = importlib.util.module_from_spec(spec)
spec.loader.exec_module(candidate_validation)


class UpdateTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "pins"
        shutil.copytree(ROOT / "src/homebrew", self.root)
        self.pins = updates.load_pins(self.root)
        self.now = datetime(2027, 1, 1, tzinfo=timezone.utc)
        parts = self.pins["ghostty"]["version"].split(".")
        parts[-1] = str(int(parts[-1]) + 1)
        self.next_version = ".".join(parts)

    def candidate(self, pin, cutoff):
        self.cutoffs.append(cutoff)
        source = (self.root / pin["recipe"]).read_text()
        if pin["recipe"] == "Casks/ghostty.rb":
            source = source.replace('version "{}"'.format(pin['version']), f'version "{self.next_version}"')
        return source, "a" * 40, "2026-12-20T00:00:00Z"

    def test_regular_age_cutoff(self):
        self.cutoffs = []
        with patch.object(updates, "recipe_at", side_effect=self.candidate):
            updates.update(self.root, "regular", self.now)
        self.assertEqual(self.cutoffs, [self.now - timedelta(days=7)] * 3)
        self.assertEqual(updates.load_pins(self.root)["ghostty"]["version"], self.next_version)

    def test_security_requires_explicit_evidence(self):
        self.cutoffs = []
        with patch.object(updates, "recipe_at", side_effect=self.candidate), patch.object(updates, "security_evidence", return_value=[]):
            updates.update(self.root, "security", self.now)
        self.assertEqual(self.cutoffs, [None] * 3)
        self.assertEqual(updates.load_pins(self.root), self.pins)
        with patch.object(updates, "recipe_at", side_effect=self.candidate), patch.object(updates, "security_evidence", return_value=["GHSA-test"]):
            updates.update(self.root, "security", self.now)
        self.assertEqual(updates.load_pins(self.root)["ghostty"]["version"], self.next_version)

    def test_same_version_checksum_change_rejected(self):
        def altered(pin, cutoff):
            return (self.root / pin["recipe"]).read_text() + "\n", "a" * 40, "2026-12-20T00:00:00Z"
        with patch.object(updates, "recipe_at", side_effect=altered):
            with self.assertRaisesRegex(ValueError, "without a version bump"):
                updates.update(self.root, "regular", self.now)

    def test_osv_dispatch_uses_configured_identity_and_checks_candidate(self):
        config = {"source": "osv", "ecosystem": "Example", "package": "example"}
        advisory = {"id": "OSV-example", "affected": [
            {"package": {"ecosystem": "Example", "name": "example"},
             "ranges": [{"events": [{"introduced": "0"}, {"fixed": "1.5.0"}]}]}
        ]}
        with patch.object(updates, "osv", side_effect=[[advisory], []]) as query:
            self.assertEqual(updates.security_evidence(config, "1.4.0", "1.5.0"), ["OSV-example"])
            self.assertEqual([call.args for call in query.call_args_list],
                             [(config, "1.4.0"), (config, "1.5.0")])
        with patch.object(updates, "osv", side_effect=[[advisory], [advisory]]):
            self.assertEqual(updates.security_evidence(config, "1.4.0", "1.5.0"), [])
        advisory["affected"][0]["package"]["name"] = "unrelated"
        with patch.object(updates, "osv", return_value=[advisory]):
            self.assertEqual(updates.security_evidence(config, "1.4.0", "1.5.0"), [])

    def test_github_dispatch_uses_configured_repo_and_filter(self):
        config = {"source": "github", "repo": "example/project", "package_name_contains": "desktop"}
        def advisory(name):
            return {"ghsa_id": name, "html_url": "https://example.com/advisory",
                    "vulnerabilities": [{"package": {"name": name},
                                         "vulnerable_version_range": ">= 1.0.0, < 1.5.0",
                                         "patched_versions": "1.5.0"}]}
        with patch.object(updates, "gh", return_value=[advisory("example-desktop"), advisory("example-web")]) as query:
            self.assertEqual(updates.security_evidence(config, "1.4.0", "1.5.0"), ["example-desktop"])
            query.assert_called_once_with("repos/example/project/security-advisories?state=published&per_page=100")

    def test_advisory_range(self):
        self.assertTrue(updates.affected_by_range("1.4.0", ">= 1.0.0, < 1.5.0"))
        self.assertFalse(updates.affected_by_range("1.5.0", ">= 1.0.0, < 1.5.0"))
        self.assertIsNone(updates.affected_by_range("1.4.0", "^1.0.0"))


class CandidateTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.repo = Path(self.temp.name) / "repo"
        self.root = self.repo / "src/homebrew"
        shutil.copytree(ROOT / "src/homebrew", self.root)
        self.patch = Path(self.temp.name) / "candidate.patch"
        (self.repo / "unrelated.txt").write_text("original")
        self.git("init", "-q")
        self.git("add", ".")
        self.git("-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", "baseline")

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.repo), *args], text=True)

    def capture(self):
        self.patch.write_text(self.git("diff"))
        self.git("restore", ".")

    def test_valid_version_update(self):
        pins = updates.load_pins(self.root)
        target = pins["ghostty"]
        source = (self.root / target["recipe"]).read_text()
        next_version = ".".join(target["version"].split(".")[:-1] + ["999"])
        source = source.replace(f'version "{target["version"]}"', f'version "{next_version}"')
        def candidate(pin, cutoff):
            return (source if pin == target else (self.root / pin["recipe"]).read_text(),
                    "a" * 40, "2026-12-20T00:00:00Z")
        with patch.object(updates, "recipe_at", side_effect=candidate):
            updates.update(self.root, "regular", datetime(2027, 1, 1, tzinfo=timezone.utc))
        self.capture()
        candidate_validation.apply_candidate(self.repo, self.patch)
        self.assertEqual(updates.load_pins(self.root)["ghostty"]["version"], next_version)

    def test_security_configuration_change_rejected(self):
        pins = updates.load_pins(self.root)
        pins["ghostty"]["security"]["repo"] = "unrelated/repo"
        (self.root / "pins.json").write_text(json.dumps(pins, indent=2) + "\n")
        self.capture()
        with self.assertRaisesRegex(ValueError, "package configuration"):
            candidate_validation.apply_candidate(self.repo, self.patch)

    def test_unrelated_file_rejected(self):
        (self.repo / "unrelated.txt").write_text("modified")
        self.capture()
        with self.assertRaisesRegex(ValueError, "Unexpected candidate files"):
            candidate_validation.apply_candidate(self.repo, self.patch)


if __name__ == "__main__":
    unittest.main()
