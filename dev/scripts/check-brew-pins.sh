#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() (
    [[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || {
        printf '%s\n' 'Exact Homebrew installation tests require a disposable GitHub-hosted macOS runner.' >&2
        return 1
    }
    local scratch
    scratch=$(mktemp -d)
    trap 'rm -rf -- "$scratch"' EXIT
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
    # The host image can include a preinstalled formula. Remove only our
    # declared formula on this disposable runner; never prune dependencies.
    if [[ -n "$(brew list --formula --versions zsh)" ]]; then
        brew uninstall --formula --ignore-dependencies zsh
    fi
    # Runner images can ship outdated dependencies; brew test refuses to
    # exercise a formula against them. Refresh only zsh's dependencies on this
    # disposable host before compiling, not after the pinned installation.
    unset HOMEBREW_NO_INSTALL_UPGRADE
    brew install --formula ncurses pcre2 texinfo
    python3 "$ROOT/src/lib/brew_packages.py" "$ROOT/src/homebrew" plan >"$scratch/plan.json"
    python3 "$ROOT/src/lib/brew_packages.py" "$ROOT/src/homebrew" preview "$scratch/plan.json"
    python3 - "$scratch/plan.json" <<'PYTHON'
import json, sys
assert {item["name"] for item in json.load(open(sys.argv[1]))} == {"zsh", "ghostty", "bitwarden"}
PYTHON
    python3 "$ROOT/src/lib/brew_packages.py" "$ROOT/src/homebrew" apply "$scratch/plan.json"
    [[ "$(python3 "$ROOT/src/lib/brew_packages.py" "$ROOT/src/homebrew" plan)" == '[]' ]]
    brew test daniel-price/dotfiles-pins/zsh
)

main "$@"
