#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() {
    git -C "$ROOT" apply "${1:?Missing candidate patch}"
    bash "$ROOT/dev/scripts/check-brew-pins.sh"
}

main "$@"
