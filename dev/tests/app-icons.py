#!/usr/bin/env python3
"""Regression checks for app-icon detection and local overrides."""
from pathlib import Path
import runpy
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
mod = runpy.run_path(str(ROOT / "src/bin/,fix-app-icons"))
entries = mod["entries"]
candidates = mod["candidates"]
corrected = mod["corrected"]
write_override = mod["write_override"]

DESKTOP = """[Desktop Entry]
Type=Application
Name=Bitwarden
Exec=flatpak run com.bitwarden.desktop %U
Icon=com.bitwarden.desktop
StartupWMClass=com.bitwarden.desktop
Actions=New;
[Desktop Action New]
Name=New Window
Exec=flatpak run com.bitwarden.desktop
"""


class AppIcons(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.user = self.base / "user"
        self.system = self.base / "system"
        (self.system / "applications").mkdir(parents=True)
        self.source = self.system / "applications/com.bitwarden.desktop.desktop"
        self.source.write_text(DESKTOP)

    def catalog(self):
        return entries(self.user, [self.system])

    def test_mismatch_and_repair(self):
        catalog = self.catalog()
        result, matched = candidates("bitwarden", catalog)
        self.assertFalse(matched)
        self.assertEqual(len(result), 1)
        self.assertFalse(self.user.exists())
        write_override(result[0], "bitwarden", self.user)
        override = self.user / "applications" / self.source.name
        self.assertEqual(override.read_text(), DESKTOP.replace(
            "StartupWMClass=com.bitwarden.desktop", "StartupWMClass=bitwarden"))
        self.assertEqual(self.source.read_text(), DESKTOP)
        self.assertTrue(candidates("bitwarden", self.catalog())[1])

    def test_ambiguous(self):
        (self.source.parent / "other.bitwarden.desktop").write_text(DESKTOP)
        result, matched = candidates("bitwarden", self.catalog())
        self.assertFalse(matched)
        self.assertEqual(len(result), 2)

    def test_java_class_matches_launcher_name(self):
        (self.source.parent / "runelite.desktop").write_text(
            DESKTOP.replace("Bitwarden", "RuneLite"))
        result, matched = candidates("net-runelite-client-RuneLite", self.catalog())
        self.assertFalse(matched)
        self.assertEqual([e.id for e in result], ["runelite.desktop"])

    def test_insert_before_action(self):
        content = DESKTOP.replace("StartupWMClass=com.bitwarden.desktop\n", "")
        self.assertEqual(corrected(content, "bitwarden").split("[Desktop Action")[0].count(
            "StartupWMClass=bitwarden"), 1)
        self.assertEqual(corrected(content, "bitwarden").split("[Desktop Action")[1],
                         content.split("[Desktop Action")[1])

    def test_existing_user_entry_backup(self):
        dest = self.user / "applications" / self.source.name
        dest.parent.mkdir(parents=True)
        dest.write_text(DESKTOP)
        entry = self.catalog()[dest.name]
        write_override(entry, "bitwarden", self.user)
        backups = list(dest.parent.glob("*.backup-*"))
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_text(), DESKTOP)

    def test_refuse_local_symlink_and_changed_source(self):
        entry = self.catalog()[self.source.name]
        dest = self.user / "applications" / self.source.name
        dest.parent.mkdir(parents=True)
        dest.symlink_to(self.source)
        with self.assertRaises(ValueError):
            write_override(entry, "bitwarden", self.user)
        dest.unlink()
        self.source.write_text(DESKTOP + "# changed\n")
        with self.assertRaises(ValueError):
            write_override(entry, "bitwarden", self.user)
        self.assertFalse(dest.exists())

    def test_reject_injected_key(self):
        with self.assertRaises(ValueError):
            corrected(DESKTOP, "x\nExec=bad")

    def test_hidden_user_entry_masks_system(self):
        dest = self.user / "applications" / self.source.name
        dest.parent.mkdir(parents=True)
        dest.write_text("[Desktop Entry]\nHidden=true\n")
        self.assertNotIn(dest.name, self.catalog())


if __name__ == "__main__":
    unittest.main()
