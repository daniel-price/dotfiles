#!/usr/bin/env bats

setup() {
    SCRIPT="$BATS_TEST_DIRNAME/../../../src/bin/,test-env"
    export PODMAN_LOG="$BATS_TEST_TMPDIR/podman.log"
    export ROOTLESS=true
    export REAL_BASH="$(command -v bash)"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat >"$BATS_TEST_TMPDIR/bin/podman" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == info ]]; then
    printf '%s\n' "$ROOTLESS"
else
    printf '%s\n' "$@" >>"$PODMAN_LOG"
    if [[ "$1" == run && "${MOCK_EXECUTE:-false}" == true ]]; then
        while [[ "$1" != bash ]]; do shift; done
        shift
        HOME="$MOCK_HOME" PATH="$MOCK_BIN:$PATH" "$REAL_BASH" "$@"
    fi
fi
SH
    chmod +x "$BATS_TEST_TMPDIR/bin/podman"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "PR number selects the GitHub pull request head" {
    run "$SCRIPT" 107
    [ "$status" -eq 0 ]
    grep -Fx 'refs/pull/107/head' "$PODMAN_LOG"
    grep -Fx -- '--rm' "$PODMAN_LOG"
    grep -Fx -- '--http-proxy=false' "$PODMAN_LOG"
    ! grep -Ex -- '(-v|--volume|--mount|--privileged|--env-host)(=.*)?' "$PODMAN_LOG"
}

@test "branch selects the exact remote branch" {
    run "$SCRIPT" feature/new-bootstrap
    [ "$status" -eq 0 ]
    grep -Fx 'refs/heads/feature/new-bootstrap' "$PODMAN_LOG"
}

@test "invalid ref is rejected before invoking Podman" {
    run "$SCRIPT" 'invalid branch'
    [ "$status" -ne 0 ]
    [ ! -e "$PODMAN_LOG" ]
}

@test "rootful Podman is refused before building or running" {
    export ROOTLESS=false
    run "$SCRIPT" 107
    [ "$status" -ne 0 ]
    [ ! -e "$PODMAN_LOG" ]
}

@test "startup command and its arguments are forwarded literally" {
    run "$SCRIPT" 123 -c ,dotfiles bootstrap --no-update 'argument with spaces' '$(not-a-command); *'
    [ "$status" -eq 0 ]
    [ "$(tail -n 6 "$PODMAN_LOG")" = "$(printf '%s\n' refs/pull/123/head ,dotfiles bootstrap --no-update 'argument with spaces' '$(not-a-command); *')" ]
}

@test "invalid startup options are rejected before invoking Podman" {
    run "$SCRIPT" 123 -c
    [ "$status" -ne 0 ]
    run "$SCRIPT" 123 -c ''
    [ "$status" -ne 0 ]
    run "$SCRIPT" 123 --unknown
    [ "$status" -ne 0 ]
    [ ! -e "$PODMAN_LOG" ]
}

@test "startup command runs in the checkout and a failure leaves the shell open" {
    export MOCK_EXECUTE=true
    export MOCK_HOME="$BATS_TEST_TMPDIR/container-home"
    export MOCK_BIN="$BATS_TEST_TMPDIR/container-bin"
    mkdir -p "$MOCK_HOME" "$MOCK_BIN"
    cat >"$MOCK_BIN/git" <<'SH'
#!/bin/bash
case "$1" in
    init)
        mkdir -p "$HOME/.dotfiles/src/bin"
        cat >"$HOME/.dotfiles/src/bin/,dotfiles" <<'CMD'
#!/bin/bash
[[ "$PWD" == "$HOME/.dotfiles" && "$1" == bootstrap && "$2" == --no-update && "$3" == 'two words' ]] || exit 99
echo 'startup command executed'
exit 7
CMD
        chmod +x "$HOME/.dotfiles/src/bin/,dotfiles"
        ;;
    rev-parse) echo abc123 ;;
esac
SH
    cat >"$MOCK_BIN/bash" <<'SH'
#!/bin/bash
[[ "$*" == '--noprofile --norc -i' ]] || exit 99
echo 'interactive shell opened'
SH
    chmod +x "$MOCK_BIN/git" "$MOCK_BIN/bash"
    run "$SCRIPT" 123 -c ,dotfiles bootstrap --no-update 'two words'
    [ "$status" -eq 0 ]
    [[ "$output" == *'startup command executed'* ]]
    [[ "$output" == *'Command exited with status 7.'* ]]
    [[ "$output" == *'interactive shell opened'* ]]
}
