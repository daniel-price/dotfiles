#!/usr/bin/env bash
mise_command() {
    local candidate
    if command -v mise >/dev/null 2>&1; then
        printf 'mise\n'
        return 0
    fi
    if [[ -n "${HOME:-}" ]]; then
        candidate="$HOME/.local/bin/mise"
        if [[ -x "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    fi
    return 1
}

trust_mise_config_dir() {
    local dir=$1
    local trusted=${MISE_TRUSTED_CONFIG_PATHS:-}
    if [[ -n "$trusted" ]]; then
        export MISE_TRUSTED_CONFIG_PATHS="$dir:$trusted"
    else
        export MISE_TRUSTED_CONFIG_PATHS="$dir"
    fi
}

toml_escape() {
    local value=$1
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    printf '%s' "$value"
}

mise_supports_dot() {
    local mise=$1 output version major rest minor patch
    output=$("$mise" --version 2>/dev/null) || return 1
    version=${output%% *}
    version=${version#v}
    major=${version%%.*}
    rest=${version#*.}
    [[ "$rest" != "$version" ]] || return 1
    minor=${rest%%.*}
    patch=${rest#*.}
    [[ "$patch" != "$rest" ]] || return 1
    patch=${patch%%.*}
    case "$major$minor$patch" in
    '' | *[!0-9]*) return 1 ;;
    esac
    if ((major > 2026)) ||
        ((major == 2026 && minor > 11)) ||
        ((major == 2026 && minor == 11 && patch >= 9)); then
        return 0
    fi
    return 1
}

# Called only after the explicit package-install confirmation. APT invokes sudo
# via PATH (see the mise package preview). Authenticate on the original terminal
# before starting Gum, then disallow later password prompts during the step.
# The wrapper is private, temporary and scoped to this one approved invocation.
# Refresh APT only when mise actually requests an APT install, not for Flatpak.
install_reviewed_packages() (
    local platform=$1 mise=$2 sudo_path scratch
    [[ "$platform" == debian ]] || return 2

    sudo_path=$(type -P sudo) || {
        error 'sudo is required to install the reviewed OS packages.'
        return 1
    }
    if ! "$sudo_path" -n -v >/dev/null 2>&1; then
        "$sudo_path" -v || {
            error 'Could not authenticate for OS package installation.'
            return 1
        }
        # sudo's password prompt may leave the cursor on the same line.
        if [[ -t 2 ]]; then
            printf '\n' >&2
        fi
    fi

    scratch=$(make_temp_dir_physical dotfiles-package-sudo) || {
        error 'Could not create the temporary noninteractive sudo wrapper.'
        return 1
    }
    trap 'rm -rf -- "$scratch"' EXIT
    cat >"$scratch/sudo" <<'SUDO' || return 1
#!/usr/bin/env bash
# Use the same noninteractive sudo for the refresh and the package installation.
# Reuse a successful explicit refresh performed by mise (e.g. for a new source).
case "${1:-}" in
apt | apt-get | */apt | */apt-get)
    for arg in "$@"; do
        case "$arg" in
        update)
            "$DOTFILES_PACKAGE_SUDO" -n "$1" -o APT::Update::Error-Mode=any "${@:2}" || exit $?
            : >"$DOTFILES_APT_REFRESHED"
            exit $?
            ;;
        install)
            if [[ ! -f "$DOTFILES_APT_REFRESHED" ]]; then
                printf '%s\n' 'Refreshing APT package index before installation.'
                "$DOTFILES_PACKAGE_SUDO" -n apt-get update -o APT::Update::Error-Mode=any || {
                    printf '%s\n' 'APT index refresh failed; package installation skipped.' >&2
                    exit 1
                }
                : >"$DOTFILES_APT_REFRESHED" || exit 1
            fi
            exec "$DOTFILES_PACKAGE_SUDO" -n "$1" -o APT::Get::allow-downgrades=false "${@:2}"
            ;;
        esac
    done
    ;;
esac
exec "$DOTFILES_PACKAGE_SUDO" -n "$@"
SUDO
    chmod 700 "$scratch/sudo" || return 1

    run_step 'Installing OS packages' env DOTFILES_PACKAGE_SUDO="$sudo_path" \
        DOTFILES_APT_REFRESHED="$scratch/apt-refreshed" \
        PATH="$scratch:$PATH" "$mise" -C / bootstrap packages apply --yes
)

# Preview and apply the same reviewed package plan. On Linux, preserve newer
# installed APT versions by selecting a private package-only mise manifest.
provision_reviewed_packages() (
    local platform=$1 mise=$2 root=$3 scratch
    if [[ "$platform" == debian ]]; then
        scratch=$(make_temp_dir_physical dotfiles-apt-plan) ||
            die 'Could not create the private APT plan.'
        trap 'rm -rf -- "$scratch"' EXIT
        python3 "$root/src/lib/apt_packages.py" "$MISE_GLOBAL_CONFIG_FILE" \
            >"$scratch/mise.toml" 2>>"$DOTFILES_LOG_FILE" ||
            die "Could not prepare reviewed APT pins. See $DOTFILES_LOG_FILE."
        MISE_GLOBAL_CONFIG_FILE="$scratch/mise.toml" apply_reviewed_package_plan "$platform" "$mise"
    else
        provision_brew_packages "$root"
    fi
)

apply_reviewed_package_plan() {
    local platform=$1 mise=$2 status=0
    if "$mise" -C / bootstrap packages status --missing >/dev/null 2>&1; then
        info 'Reviewed OS packages are already installed.'
    else
        preview_step "$mise" -C / bootstrap packages apply --dry-run ||
            die 'Could not preview OS package installation.'
        if confirm "Install missing OS packages, upgrade to reviewed versions and configure required sources (full plan in $DOTFILES_LOG_FILE)?"; then
            install_reviewed_packages "$platform" "$mise" || status=$?
            if ((status != 0)); then
                if [[ "$platform" == debian ]]; then
                    report_error "OS package installation failed. Check apt-cache policy for unavailable pins; no unreviewed version is substituted. See $DOTFILES_LOG_FILE."
                else
                    report_error "OS package installation failed. See $DOTFILES_LOG_FILE."
                fi
                return "$status"
            fi
            if ! command -v zsh >/dev/null 2>&1 || ! zsh --version >/dev/null 2>&1; then
                die 'OS package installation finished but zsh is still unavailable.'
            fi
        else
            log 'Skipped OS package installation.'
        fi
    fi
}

# Homebrew does not resolve historical exact package versions from a version
# string. Preview the reviewed local recipes, then apply only that plan.
provision_brew_packages() (
    local root=$1 scratch
    scratch=$(make_temp_dir_physical dotfiles-brew-plan) ||
        die 'Could not create the private Homebrew package plan.'
    trap 'rm -rf -- "$scratch"' EXIT
    command -v brew >/dev/null 2>&1 || die 'Homebrew is required for macOS packages.'
    python3 "$root/src/lib/brew_packages.py" "$root/src/homebrew" plan \
        >"$scratch/plan.json" 2>>"$DOTFILES_LOG_FILE" ||
        die "Could not prepare reviewed Homebrew pins. See $DOTFILES_LOG_FILE."
    if [[ "$(cat "$scratch/plan.json")" == '[]' ]]; then
        info 'Reviewed OS packages are already installed.'
        return 0
    fi
    preview_step python3 "$root/src/lib/brew_packages.py" "$root/src/homebrew" preview "$scratch/plan.json" ||
        die 'Could not preview reviewed Homebrew packages.'
    if confirm "Install missing OS packages and upgrade to reviewed versions (Homebrew manages dependencies; full plan in $DOTFILES_LOG_FILE)?"; then
        run_step --terminal-input 'Installing OS packages' python3 "$root/src/lib/brew_packages.py" "$root/src/homebrew" apply "$scratch/plan.json" ||
            die "Could not install exact reviewed Homebrew packages. No unreviewed version is substituted. See $DOTFILES_LOG_FILE."
        if ! command -v zsh >/dev/null 2>&1 || ! zsh --version >/dev/null 2>&1; then
            die 'OS package installation finished but zsh is still unavailable.'
        fi
    else
        log 'Skipped OS package installation.'
    fi
)
