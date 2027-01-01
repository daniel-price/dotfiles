#!/usr/bin/env python3
"""Regression tests for Homebrew version age and advisory policy."""

from datetime import datetime, timedelta, timezone
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("update_brew_pins", ROOT / "dev/scripts/update-brew-pins.py")
updates = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updates)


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

    def test_advisory_range(self):
        self.assertTrue(updates.affected_by_range("1.4.0", ">= 1.0.0, < 1.5.0"))
        self.assertFalse(updates.affected_by_range("1.5.0", ">= 1.0.0, < 1.5.0"))
        self.assertIsNone(updates.affected_by_range("1.4.0", "^1.0.0"))


if __name__ == "__main__":
    unittest.main()
