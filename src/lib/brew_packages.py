#!/usr/bin/env python3
"""Install only the reviewed macOS recipes after an explicit package plan."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

TAP = "daniel-price/dotfiles-pins"
OWNER = ".dotfiles-owned"
RECIPES = {
    "zsh": ("formula", "Homebrew/homebrew-core", "Formula/z/zsh.rb", "Formula/zsh.rb"),
    "ghostty": ("cask", "Homebrew/homebrew-cask", "Casks/g/ghostty.rb", "Casks/ghostty.rb"),
    "bitwarden": ("cask", "Homebrew/homebrew-cask", "Casks/b/bitwarden.rb", "Casks/bitwarden.rb"),
}
APP_NAMES = {"ghostty": "Ghostty.app", "bitwarden": "Bitwarden.app"}


def version_key(version):
    match = re.fullmatch(r"(\d+)\.(\d+)(?:\.(\d+))?(?:_(\d+))?", version)
    if not match:
        raise ValueError(f"Unrecognised package version {version!r}; review manually")
    return tuple(int(part or "0") for part in match.groups())


def recipe_version(name, text):
    if name == "zsh":
        matches = re.findall(r'/zsh-(\d+\.\d+(?:\.\d+)?)\.tar\.', text)
        if not matches or len(set(matches)) != 1:
            raise ValueError("Could not identify the zsh source version")
        version = matches[0]
        revision = re.search(r"^  revision (\d+)$", text, re.M)
        if revision:
            version += "_" + revision[1]
    else:
        match = re.search(r'^  version "([^"]+)"$', text, re.M)
        if not match:
            raise ValueError(f"Could not identify the {name} cask version")
        version = match[1]
    version_key(version)
    if "sha256 :no_check" in text or not re.search(r'"[0-9a-f]{64}"', text):
        raise ValueError(f"Missing reviewed download checksum for {name}")
    return version


def load_pins(root):
    pins = json.loads((root / "pins.json").read_text())
    if set(pins) != set(RECIPES):
        raise ValueError("Unexpected Homebrew package set")
    for name, pin in pins.items():
        if tuple(pin[key] for key in ("kind", "repo", "path", "recipe")) != RECIPES[name]:
            raise ValueError(f"Unexpected recipe origin for {name}")
        if not re.fullmatch(r"[0-9a-f]{40}", pin["commit"]):
            raise ValueError(f"Invalid upstream commit for {name}")
        data = (root / pin["recipe"]).read_bytes()
        if hashlib.sha256(data).hexdigest() != pin["sha256"]:
            raise ValueError(f"Recipe checksum mismatch for {name}")
        if recipe_version(name, data.decode()) != pin["version"]:
            raise ValueError(f"Recipe version mismatch for {name}")
    return pins


class Brew:
    def __init__(self):
        self.env = dict(os.environ, HOMEBREW_NO_AUTO_UPDATE="1", HOMEBREW_NO_INSTALL_CLEANUP="1")

    def read(self, *args):
        return subprocess.check_output(["brew", *args], text=True, env=self.env).strip()

    def run(self, *args):
        subprocess.run(["brew", *args], env=self.env, check=True)

    def installed(self, kind):
        result = {}
        for row in self.read("list", "--" + kind, "--versions").splitlines():
            name, *versions = row.split()
            if versions:
                name = name.rsplit("/", 1)[-1]
                if name not in RECIPES:
                    continue
                if name in result:
                    raise ValueError(f"Multiple installed Homebrew packages named {name}")
                result[name] = versions
        return result

    def app_version(self, name, receipt):
        app = APP_NAMES[name]
        candidates = {Path("/Applications") / app, Path.home() / "Applications" / app}
        if receipt:
            for row in self.read("list", "--cask", name).splitlines():
                # Homebrew may list installed app bundles or their contents.
                path = Path(row.strip())
                for parent in (path, *path.parents):
                    if parent.name == app and parent.is_absolute():
                        candidates.add(parent)
        versions = []
        for path in candidates:
            if not path.exists():
                continue
            with (path / "Contents/Info.plist").open("rb") as stream:
                versions.append(str(plistlib.load(stream)["CFBundleShortVersionString"]))
        if len(set(versions)) > 1:
            raise ValueError(f"Multiple {app} versions found; resolve manually")
        if receipt and not versions:
            raise ValueError(f"{app} has a Homebrew receipt but no identifiable bundle; resolve manually")
        return versions[0] if versions else None


def make_plan(pins, brew):
    installed = {kind: brew.installed(kind) for kind in ("formula", "cask")}
    plan = []
    for name, pin in pins.items():
        kind, target = pin["kind"], pin["version"]
        receipt = installed[kind].get(name, [])
        current = max(receipt, key=version_key) if receipt else None
        if kind == "cask":
            actual = brew.app_version(name, receipt)
            if actual and current and version_key(actual) < version_key(current):
                raise ValueError(f"{name} app is older than its receipt; resolve manually")
            current = actual
        if current is not None and version_key(current) >= version_key(target):
            continue
        if current and not receipt:
            raise ValueError(f"Existing {name} is not managed by Homebrew; refusing to overwrite it")
        plan.append({"name": name, "kind": kind, "installed": current,
                     "version": target, "sha256": pin["sha256"]})
    return plan


def prepare_tap(root, pins, brew):
    # A non-Git tap is local-only: brew update cannot pull moving definitions.
    # Never overwrite a foreign tap, symlinks or unexpected recipe files.
    base = Path(brew.read("--repository"))
    tap = base / "Library/Taps/daniel-price/homebrew-dotfiles-pins"
    for parent in (tap, *tap.parents):
        if parent == base:
            break
        if parent.is_symlink():
            raise ValueError(f"Refusing symlink in managed tap path: {parent}")
    expected = {OWNER, "LICENSE.txt", "Formula", "Casks", *(pin["recipe"] for pin in pins.values())}
    if tap.exists():
        paths = list(tap.rglob("*"))
        if (not tap.is_dir() or any(p.is_symlink() for p in paths)
                or {str(p.relative_to(tap)) for p in paths} != expected
                or (tap / OWNER).read_text() != TAP + "\n"):
            raise ValueError(f"Existing tap is not the owned local tap: {tap}")
    else:
        tap.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=tap.parent) as temporary:
            staged = Path(temporary) / "tap"
            staged.mkdir()
            (staged / OWNER).write_text(TAP + "\n")
            shutil.copyfile(root / "LICENSE.txt", staged / "LICENSE.txt")
            for pin in pins.values():
                source = root / pin["recipe"]
                dest = staged / pin["recipe"]
                dest.parent.mkdir(exist_ok=True)
                shutil.copyfile(source, dest)
            staged.rename(tap)
        return
    for pin in pins.values():
        dest = tap / pin["recipe"]
        with tempfile.NamedTemporaryFile(dir=dest.parent, delete=False) as file:
            try:
                file.write((root / pin["recipe"]).read_bytes())
                file.close()
                os.replace(file.name, dest)
            finally:
                if os.path.exists(file.name):
                    os.unlink(file.name)


def apply(root, pins, brew, approved):
    if make_plan(pins, brew) != approved:
        raise ValueError("Package state or reviewed recipes changed; preview again")
    if not approved:
        return
    prepare_tap(root, pins, brew)
    for item in approved:
        name, kind, target = item["name"], item["kind"], item["version"]
        # Fully qualified installs trust only the specific reviewed recipe.
        # No force, no uninstall, no zap, no automatic fallback to the core tap.
        action = "upgrade" if item["installed"] else "install"
        qualified = f"{TAP}/{name}"
        brew.run("trust", "--" + kind, qualified)
        metadata = json.loads(brew.read("info", "--json=v2", "--" + kind, qualified))
        if kind == "formula":
            formula = metadata["formulae"][0]
            version = formula["versions"]["stable"]
            if formula.get("revision", 0):
                version += "_" + str(formula["revision"])
        else:
            version = metadata["casks"][0]["version"]
        if version != target:
            raise ValueError(f"Homebrew resolved {name} to {version}, not {target}")
        flags = ["--" + kind]
        if kind == "formula":
            flags.append("--build-from-source")
        if action == "upgrade" and kind == "cask":
            flags.append("--greedy-auto-updates")
        brew.run(action, *flags, qualified)
        current = brew.installed(kind).get(name, [])
        if target not in current:
            raise ValueError(f"{name} did not install the exact reviewed version {target}")
        if kind == "cask" and brew.app_version(name, current) != target:
            raise ValueError(f"{name} installed bundle version does not match {target}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("mode", choices=["plan", "preview", "apply"])
    parser.add_argument("plan_file", type=Path, nargs="?")
    args = parser.parse_args()
    try:
        pins = load_pins(args.root)
        if args.mode == "plan":
            print(json.dumps(make_plan(pins, Brew())))
        else:
            approved = json.loads(args.plan_file.read_text())
            if args.mode == "preview":
                for item in approved:
                    print(f"{item['name']}: {item['installed'] or 'missing'} -> {item['version']} (reviewed local tap)")
            else:
                apply(args.root, pins, Brew(), approved)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        print(f"Homebrew package plan: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
