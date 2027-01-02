#!/usr/bin/env python3
"""Tests for publication-age and security-only APT pin update policy."""

import datetime as dt
import importlib.util
import shutil
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("update_apt_pins", ROOT / "dev/scripts/update-apt-pins.py")
updates = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updates)

NOW = dt.datetime(2026, 12, 31, tzinfo=dt.timezone.utc)


def published(version, days, pocket="Updates"):
    return {
        "binary_package_version": version,
        "pocket": pocket,
        "date_published": (NOW - dt.timedelta(days=days)).isoformat(),
    }


@unittest.skipUnless(shutil.which("dpkg"), "dpkg required for Debian version ordering")
class PinUpdates(unittest.TestCase):
    def select(self, entries, *, official=True, security_only=False):
        return updates.select_version("1.0", entries, official=official,
                                      security_only=security_only, now=NOW)

    def test_seven_day_cutoff_uses_publication_not_string_order(self):
        self.assertEqual(self.select([published("1.9", 8), published("1.10", 7),
                                      published("1.11", 6)]), "1.10")

    def test_security_exemption_and_daily_security_only(self):
        entries = [published("3.0", 8), published("2.0", 0, "Security")]
        self.assertEqual(self.select(entries, security_only=True), "2.0")
        self.assertEqual(self.select(entries), "3.0")

    def test_ppa_has_no_security_age_exemption(self):
        self.assertEqual(self.select([published("2.0", 1, "Release"),
                                      published("3.0", 2, "Security")], official=False), "1.0")
        self.assertEqual(self.select([published("2.0", 7, "Release")], official=False), "2.0")

    def test_no_downgrade_or_unknown_publication_date(self):
        entries = [published("0.9", 10), {"binary_package_version": "2.0", "pocket": "Updates"},
                   published("3.0", 90, "Proposed")]
        self.assertEqual(self.select(entries), "1.0")

    def test_real_config_origin_and_pin_changes(self):
        manifest = ROOT / "src/mise.toml"
        bootstrap = updates.read_bootstrap(manifest)
        pins = updates.apt_pins(bootstrap)
        self.assertEqual(updates.archive_for("ghostty", bootstrap["apt"]["sources"]),
                         updates.API + "/~mkasberg/+archive/ubuntu/ghostty-ubuntu")
        self.assertEqual(updates.archive_for("sqlite3", bootstrap["apt"]["sources"]), updates.UBUNTU)
        requested = []

        def fetch(name, archive):
            requested.append((name, archive))
            if name == "sqlite3":
                return [published("99.0", 0, "Security")]
            return [published(pins[name], 10, "Release")]

        changes = updates.proposed_changes(manifest, security_only=True, now=NOW, fetch=fetch)
        self.assertEqual(changes, {"sqlite3": (pins["sqlite3"], "99.0")})
        self.assertNotIn("ghostty", [name for name, _ in requested])
        changed = updates.replace_pin(manifest.read_text(), "sqlite3", pins["sqlite3"], "99.0")
        self.assertEqual(changed.count('version = "99.0"'), 1)
        with self.assertRaises(ValueError):
            updates.replace_pin(changed, "sqlite3", pins["sqlite3"], "99.0")


if __name__ == "__main__":
    unittest.main()
