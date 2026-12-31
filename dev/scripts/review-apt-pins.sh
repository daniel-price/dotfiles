#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() {
    local mode=${1:-}
    local -a flags=()
    case "$mode" in
    regular) ;;
    security) flags+=(--security-only) ;;
    *)
        printf 'Usage: %s regular|security [--verify]\n' "$0" >&2
        return 2
        ;;
    esac
    cd "$ROOT"
    case "${2:-}" in
    '')
        PYTHONDONTWRITEBYTECODE=1 python3 "$ROOT/dev/scripts/update-apt-pins.py" ${flags[@]+"${flags[@]}"}
        ;;
    --verify)
        PYTHONDONTWRITEBYTECODE=1 python3 "$ROOT/dev/tests/apt-pin-updates.py"
        if ! git diff --quiet -- src/mise.toml; then
            git diff --check
            bash "$ROOT/dev/scripts/check-apt-pins.sh"
        fi
        ;;
    *) return 2 ;;
    esac
}

main "$@"
