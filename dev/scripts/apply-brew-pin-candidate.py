#!/usr/bin/env python3
"""Validate an automated pin patch against the trusted checkout's configuration."""

from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src/lib"))
from brew_packages import load_pins, package_configuration


def apply_candidate(root, patch):
    def git(*args):
        return subprocess.check_output(["git", "-C", str(root), *args], text=True)

    if git("status", "--porcelain", "-z") or git("ls-files", "--others", "-z"):
        raise ValueError("Candidate validation requires a clean checkout")
    pins_root = root / "src/homebrew"
    pins = load_pins(pins_root)
    allowed = {"src/homebrew/pins.json", *(f"src/homebrew/{pin['recipe']}" for pin in pins.values())}
    patch = str(patch.resolve())
    git("apply", "--check", patch)
    git("apply", patch)
    # Use the trusted pre-patch manifest, never paths supplied by a candidate.
    changed = set(git("diff", "--name-only", "-z").split("\0")) - {""}
    if not changed <= allowed or git("ls-files", "--others", "-z"):
        raise ValueError("Unexpected candidate files")
    if git("diff", "--summary"):
        raise ValueError("Candidate may not create, delete, rename or change file modes")
    git("diff", "--check")
    if package_configuration(load_pins(pins_root)) != package_configuration(pins):
        raise ValueError("Candidate may not change package configuration")


if __name__ == "__main__":
    try:
        apply_candidate(ROOT, Path(sys.argv[1]))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Invalid Homebrew candidate: {error}")
