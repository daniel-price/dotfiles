#!/usr/bin/env bash
# Sourced helper: print the SHA-256 digest of a file using the selected platform's tool.

sha256_file() {
    local platform=$1 file=$2 output
    case "$platform" in
    debian)
        command -v sha256sum >/dev/null 2>&1 || return 1
        output=$(sha256sum "$file") || return 1
        ;;
    macos)
        command -v shasum >/dev/null 2>&1 || return 1
        output=$(shasum -a 256 "$file") || return 1
        ;;
    *) return 1 ;;
    esac
    printf '%s\n' "${output%% *}"
}
