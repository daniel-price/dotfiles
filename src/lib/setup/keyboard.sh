#!/usr/bin/env bash
# Single entry point: select an explicitly supported keyboard implementation.
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

# shellcheck source=src/lib/common.sh
source "$ROOT/src/lib/common.sh"

main() {
    case "$*" in
    '' | --apply | --restore | '--restore --apply') ;;
    -h | --help)
        printf '%s\n' 'Usage: bash src/lib/setup/keyboard.sh [--apply | --restore [--apply]]'
        return 0
        ;;
    *) die 'Unknown arguments; use --help.' ;;
    esac

    case "$(uname -s)" in
    Darwin) strategy=macos ;;
    Linux)
        case "${XDG_CURRENT_DESKTOP:-}" in
        *COSMIC* | *cosmic*) strategy=cosmic ;;
        *)
            log "Caps Lock mapping skipped: unsupported or unrecognised desktop (${XDG_CURRENT_DESKTOP:-none})."
            exit 0
            ;;
        esac
        ;;
    *)
        log 'Caps Lock remapping skipped: unsupported operating system.'
        exit 0
        ;;
    esac

    # No environment-derived path is executable; every strategy is allowlisted.
    if [[ "$strategy" == macos && "${1:-}" != --apply ]]; then
        log 'macOS keyboard preview and restore are not implemented yet; see the keyboard guide.'
        return 0
    fi
    bash "$ROOT/src/lib/setup/platforms/keyboard/$strategy.sh" "$@"
}

main "$@"
