#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() (
    local mirror mise_binary scratch
    mise_binary=$(command -v mise) || {
        printf '%s\n' 'Install the reviewed mise version before checking APT pins.' >&2
        return 1
    }
    mise_binary=$(realpath "$mise_binary")
    [[ -x "$mise_binary" ]] || return 1
    # Copy only the inputs to an isolated fixture, not the credential-bearing
    # GitHub checkout or its .git/config.
    scratch=$(mktemp -d)
    trap 'rm -rf -- "$scratch"' EXIT
    mkdir -p "$scratch/src/lib" "$scratch/dev/scripts"
    cp "$ROOT/src/mise.toml" "$scratch/src/mise.toml"
    cp "$ROOT/src/lib/apt_packages.py" "$scratch/src/lib/apt_packages.py"
    cp "$ROOT/dev/scripts/test-apt-pins.sh" "$scratch/dev/scripts/test-apt-pins.sh"
    git init -q "$scratch"
    for mirror in ubuntu pop; do
        # shellcheck disable=SC2016
        docker run --rm --platform linux/amd64 -v "$scratch:/repo:ro" \
            -v "$mise_binary:/usr/local/bin/mise:ro" ubuntu:24.04 \
            bash -c 'apt-get update -o APT::Update::Error-Mode=any && apt-get install -y --no-install-recommends git python3 ca-certificates gnupg && git config --global --add safe.directory /repo && bash /repo/dev/scripts/test-apt-pins.sh "$1"' bash "$mirror"
    done
)

main "$@"
