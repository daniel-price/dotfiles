#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

install_noninteractive() (
    log=$(mktemp "${TMPDIR:-/tmp}/dotfiles-dev-install.XXXXXXXX")
    trap 'rm -f -- "$log"' EXIT

    # Capture diagnostics from the first attempt without changing install concurrency.
    if MISE_VERBOSE=1 RUST_BACKTRACE="${RUST_BACKTRACE:-1}" "$ROOT/dev/scripts/run-mise.sh" install >"$log" 2>&1; then
        printf '✓ Installing development tools\n'
    else
        status=$?
        printf '✗ Installing development tools failed (exit %s). Diagnostics:\n' "$status" >&2
        cat "$log" >&2 || :
        return "$status"
    fi
)

main() {
    # Explicit developer setup shared by CI. The repo's trusted mise.toml owns
    # versions; enabling Git hooks is separate and requires terminal confirmation.
    if [[ -t 0 ]]; then
        "$ROOT/dev/scripts/run-mise.sh" install
        bash "$ROOT/dev/scripts/install-hooks.sh"
    else
        install_noninteractive
        printf '[info] Skipping optional Git-hook setup (noninteractive stdin).\n'
    fi
}

main "$@"
