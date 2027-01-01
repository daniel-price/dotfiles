#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() (
    [[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || {
        printf '%s\n' 'Exact Homebrew installation tests require a disposable GitHub-hosted macOS runner.' >&2
        return 1
    }
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
    unset HOMEBREW_NO_INSTALL_UPGRADE
    python3 - "$ROOT" <<'PYTHON'
from pathlib import Path
import sys

root = Path(sys.argv[1])
sys.path.insert(0, str(root / "src/lib"))
from brew_packages import apply, Brew, load_pins, make_plan, TAP

root = root / "src/homebrew"
pins = load_pins(root)
brew = Brew(pins)
formulae = [name for name, pin in pins.items() if pin["kind"] == "formula"]
# Remove only declared formulae on this disposable runner; never prune dependencies.
for name in formulae:
    if name in brew.installed("formula"):
        brew.run("uninstall", "--formula", "--ignore-dependencies", name)
# Runner images may ship outdated dependencies; refresh only explicitly declared
# CI dependencies before compiling, not after the pinned installation.
dependencies = sorted({dep for pin in pins.values() for dep in pin.get("test_dependencies", [])})
if dependencies:
    brew.run("install", "--formula", *dependencies)
plan = make_plan(pins, brew)
if {item["name"] for item in plan} != set(pins):
    raise ValueError("Expected to test a fresh installation of every configured package")
for item in plan:
    print(f"{item['name']}: {item['installed'] or 'missing'} -> {item['version']} (reviewed local tap)")
apply(root, pins, brew, plan)
if make_plan(pins, brew):
    raise ValueError("Repeated package plan is not empty")
for name in formulae:
    brew.run("test", f"{TAP}/{name}")
PYTHON
)

main "$@"
