#!/usr/bin/env bash
# Runs inside the image, not a dotfiles Git checkout.
set -euo pipefail

main() {
    # The host launcher sets this only after explicit per-launch consent.
    if [[ "${MISE_TRUSTED_CONFIG_PATHS:-}" != /workspace ]]; then
        printf '%s\n' 'Project mise trust was not approved; OpenCode was not launched.' >&2
        return 1
    fi
    mkdir -p "$XDG_CONFIG_HOME/opencode"
    cp /opt/dotfiles-opencode/AGENTS.md "$XDG_CONFIG_HOME/opencode/AGENTS.md"
    printf '%s\n' 'Installing missing project tools with mise...'
    local -a install_args=()
    if [[ -f mise.lock ]]; then
        install_args+=(--locked)
    fi
    if ! mise install "${install_args[@]+"${install_args[@]}"}"; then
        printf '%s\n' 'Project tool installation failed; OpenCode was not launched.' >&2
        return 1
    fi
    exec mise exec -- /usr/local/bin/opencode "$@"
}

main "$@"
