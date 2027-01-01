#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() {
    PYTHONDONTWRITEBYTECODE=1 python3 "$ROOT/dev/scripts/update-brew-pins.py" "${1:?Specify regular or security}"
    git -C "$ROOT" diff --check
    git -C "$ROOT" diff -- src/homebrew >"${RUNNER_TEMP:?}/brew-pins.patch"
    if [[ -s "$RUNNER_TEMP/brew-pins.patch" ]]; then
        printf '%s\n' 'changed=true' >>"${GITHUB_OUTPUT:?}"
    else
        printf '%s\n' 'changed=false' >>"${GITHUB_OUTPUT:?}"
    fi
}

main "$@"
