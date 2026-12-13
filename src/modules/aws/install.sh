#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
# shellcheck source=src/lib/common.sh
source "$ROOT/src/lib/common.sh"

# Signing key and detached signature instructions:
# https://docs.aws.amazon.com/systems-manager/latest/userguide/install-plugin-linux-verify-signature.html
main() {
    local arch base package
    [[ $(uname -s) == Linux ]] || return 0
    command -v session-manager-plugin >/dev/null && return 0
    case "$(dpkg --print-architecture)" in
    amd64) arch=ubuntu_64bit ;;
    arm64) arch=ubuntu_arm64 ;;
    *) die 'Unsupported architecture for Session Manager.' ;;
    esac
    base="https://s3.amazonaws.com/session-manager-downloads/plugin/1.2.896.0/$arch/session-manager-plugin.deb"
    confirm "Download, verify and install AWS Session Manager 1.2.896.0 ($arch) with apt?" || return 20
    scratch=$(mktemp -d) || die 'Could not create installer directory.'
    trap 'rm -rf -- "$scratch"' EXIT
    package="$scratch/session-manager-plugin.deb"
    curl -fsS "$base" -o "$package" || die 'Session Manager download failed.'
    curl -fsS "$base.sig" -o "$package.sig" || die 'Session Manager signature unavailable.'
    gpg --batch --homedir "$scratch" --dearmor -o "$scratch/aws.gpg" "$ROOT/src/modules/aws/aws-session-manager-public-key.asc" || die 'Cannot load AWS signing key.'
    gpg --batch --homedir "$scratch" --no-default-keyring --keyring "$scratch/aws.gpg" --verify "$package.sig" "$package" || die 'Invalid Session Manager signature.'
    sudo apt install "$package" || die 'Session Manager installation failed.'
    command -v session-manager-plugin >/dev/null || die "Session Manager is missing after installation."
    return 10
}

main "$@"
