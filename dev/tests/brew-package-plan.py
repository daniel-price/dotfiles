#!/usr/bin/env python3
"""Test exact reviewed macOS plans without mutating a host or invoking Homebrew."""

import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src/lib"))
from brew_packages import apply, load_pins, make_plan, prepare_tap, TAP, version_key


class FakeBrew:
    def __init__(self, base, pins):
        self.base = base
        self.pins = pins
        self.receipts = {"formula": {}, "cask": {}}
        self.apps = {}
        self.calls = []

    def read(self, *args):
        if args == ("--repository",):
            return str(self.base)
        assert args[:2] == ("info", "--json=v2"), args
        name = args[-1].split("/")[-1]
        version = self.pins[name]["version"]
        return json.dumps({"formulae": [{"versions": {"stable": version}, "revision": 0}],
                           "casks": [{"version": version}]})

    def run(self, *args):
        self.calls.append(args)
        if args[0] == "trust":
            return
        name = args[-1].split("/")[-1]
        pin = self.pins[name]
        self.receipts[pin["kind"]][name] = [pin["version"]]
        if pin["kind"] == "cask":
            self.apps[name] = pin["version"]

    def installed(self, kind):
        return self.receipts[kind]

    def app_version(self, name, receipt):
        return self.apps.get(name)


class PlanTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.root = self.base / "pins"
        shutil.copytree(ROOT / "src/homebrew", self.root)
        self.pins = load_pins(self.root)
        self.brew = FakeBrew(self.base, self.pins)

    def test_missing_exact_and_repeat(self):
        plan = make_plan(self.pins, self.brew)
        self.assertEqual({row["name"] for row in plan}, set(self.pins))
        self.assertFalse(self.brew.calls)
        apply(self.root, self.pins, self.brew, plan)
        self.assertEqual(make_plan(self.pins, self.brew), [])
        self.assertEqual([call[-1] for call in self.brew.calls if call[0] == "install"],
                         [f"{TAP}/{name}" for name in self.pins])

    def test_new_package_needs_only_recipe_and_configuration(self):
        apply(self.root, self.pins, self.brew, make_plan(self.pins, self.brew))
        recipe = 'cask "example" do\n  version "1.2.3"\n  sha256 "' + "a" * 64 + '"\nend\n'
        (self.root / "Casks/example.rb").write_text(recipe)
        self.pins["example"] = {
            "kind": "cask", "version": "1.2.3", "repo": "Homebrew/homebrew-cask",
            "path": "Casks/e/example.rb", "recipe": "Casks/example.rb",
            "commit": "b" * 40, "published": "2026-12-01T00:00:00Z",
            "sha256": hashlib.sha256(recipe.encode()).hexdigest(), "app": "Example.app",
            "security": {"source": "github", "repo": "example/example"},
        }
        (self.root / "pins.json").write_text(json.dumps(self.pins))
        pins = load_pins(self.root)
        self.brew.pins = pins
        plan = make_plan(pins, self.brew)
        self.assertEqual([row["name"] for row in plan], ["example"])
        apply(self.root, pins, self.brew, plan)
        self.assertEqual(make_plan(pins, self.brew), [])
        tap = self.base / "Library/Taps/daniel-price/homebrew-dotfiles-pins"
        self.assertEqual((tap / "Casks/example.rb").read_text(), recipe)

    def test_invalid_security_configuration_rejected(self):
        self.pins["zsh"]["security"]["source"] = "unknown"
        (self.root / "pins.json").write_text(json.dumps(self.pins))
        with self.assertRaisesRegex(ValueError, "Unsupported security source"):
            load_pins(self.root)

    def test_newer_app_preserved(self):
        self.brew.receipts["cask"]["bitwarden"] = ["2026.11.1"]
        self.brew.apps["bitwarden"] = "9999.0.0"
        self.assertNotIn("bitwarden", [row["name"] for row in make_plan(self.pins, self.brew)])

    def test_older_upgrade_and_state_drift(self):
        self.brew.receipts["formula"]["zsh"] = ["5.9"]
        plan = make_plan(self.pins, self.brew)
        self.brew.receipts["formula"]["zsh"] = ["9999.0"]
        with self.assertRaisesRegex(ValueError, "changed"):
            apply(self.root, self.pins, self.brew, plan)
        self.assertFalse(self.brew.calls)
        self.brew.receipts["formula"]["zsh"] = ["5.9"]
        apply(self.root, self.pins, self.brew, plan)
        self.assertIn(("upgrade", "--formula", "--build-from-source", f"{TAP}/zsh"), self.brew.calls)

    def test_unmanaged_old_bundle(self):
        self.brew.apps["ghostty"] = "1.0.0"
        with self.assertRaisesRegex(ValueError, "not managed"):
            make_plan(self.pins, self.brew)

    def test_reject_foreign_tap_and_tampered_recipe(self):
        tap = self.base / "Library/Taps/daniel-price/homebrew-dotfiles-pins"
        tap.mkdir(parents=True)
        (tap / "README").write_text("foreign")
        with self.assertRaises(ValueError):
            prepare_tap(self.root, self.pins, self.brew)
        self.assertEqual((tap / "README").read_text(), "foreign")
        (self.root / "Casks/ghostty.rb").write_text("changed")
        with self.assertRaisesRegex(ValueError, "checksum mismatch"):
            load_pins(self.root)

    def test_debian_style_not_used(self):
        self.assertGreater(version_key("5.10"), version_key("5.9.3"))
        self.assertGreater(version_key("5.9.3_1"), version_key("5.9.3"))


if __name__ == "__main__":
    unittest.main()
