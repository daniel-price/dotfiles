#!/usr/bin/env python3
"""Offline regression tests for the effective Base APT package plan."""

import copy
import shutil
import subprocess
import sys
import tomllib
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src/lib"))
from apt_packages import apt_pins, effective_config, installed_version, read_bootstrap, version_ge  # noqa: E402


class PackagePlan(unittest.TestCase):
    def setUp(self):
        self.bootstrap = read_bootstrap(ROOT / "src/mise.toml")
        self.pins = apt_pins(self.bootstrap)

    def test_missing_and_old_preserve_reviewed_versions(self):
        for installed in (None, "1.0"):
            plan = tomllib.loads(effective_config(self.bootstrap, lookup=lambda _: installed,
                                                 compare=lambda *_: False))
            self.assertEqual(apt_pins(plan["bootstrap"]), self.pins)
            self.assertEqual(plan["bootstrap"]["apt"], self.bootstrap["apt"])
            self.assertFalse(any(key.startswith(("brew:", "brew-cask:"))
                                 for key in plan["bootstrap"]["packages"]))
            self.assertEqual(plan["bootstrap"]["packages"]["flatpak-user:com.bitwarden.desktop"],
                             self.bootstrap["packages"]["flatpak-user:com.bitwarden.desktop"])

    def test_newer_preserved_without_mutating_reviewed_manifest(self):
        installed = "99.0"
        plan = tomllib.loads(effective_config(self.bootstrap, lookup=lambda _: installed,
                                             compare=lambda *_: True))
        self.assertEqual(set(apt_pins(plan["bootstrap"]).values()), {installed})
        self.assertEqual(apt_pins(self.bootstrap), self.pins)

    def test_unpinned_and_invalid_apt_declarations_refused(self):
        for invalid in ("latest", "", "1.0; false"):
            modified = copy.deepcopy(self.bootstrap)
            modified["packages"]["apt:zsh"]["version"] = invalid
            with self.assertRaises(ValueError):
                apt_pins(modified)

    def test_query_errors_are_not_treated_as_missing(self):
        with patch("apt_packages.subprocess.run", return_value=subprocess.CompletedProcess(
                [], 1, stdout="", stderr="dpkg database is corrupt")):
            with self.assertRaises(subprocess.CalledProcessError):
                installed_version("sqlite3")
        with patch("apt_packages.subprocess.run", return_value=subprocess.CompletedProcess(
                [], 1, stdout="", stderr="dpkg-query: no packages found matching sqlite3")):
            self.assertIsNone(installed_version("sqlite3"))

    @unittest.skipUnless(shutil.which("dpkg"), "dpkg required for Debian version ordering")
    def test_debian_version_semantics(self):
        self.assertTrue(version_ge("3.45.1-1ubuntu2.15", "3.45.1-1ubuntu2.9"))
        self.assertFalse(version_ge("1.3.1~rc1", "1.3.1"))
        self.assertTrue(version_ge("1:1.0", "2.0"))


if __name__ == "__main__":
    unittest.main()
