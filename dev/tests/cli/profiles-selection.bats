#!/usr/bin/env bats

setup() {
    source "$BATS_TEST_DIRNAME/../../../src/bin/,profiles"
    rc="$BATS_TEST_TMPDIR/miserc.local.toml"
}

@test "read selection without creating a file" {
    run edit_environment "$rc" read
    [ "$status" -eq 0 ]
    [ "$output" = '[]' ]
    [ ! -e "$rc" ]
}

@test "remove only the specified profile and preserve comments and other environments" {
    printf '%s\n' '# local selection' 'env = ["opencode","personal","personal-other"] # keep' >"$rc"
    edit_environment "$rc" remove personal
    [ "$(edit_environment "$rc" read)" = '["opencode","personal-other"]' ]
    grep -Fxq '# local selection' "$rc"
    grep -Fq '# keep' "$rc"
}

@test "remove the last profile and re-enable it" {
    edit_environment "$rc" add personal
    enabled_profile "$(edit_environment "$rc" read)" personal
    edit_environment "$rc" remove personal
    [ "$(edit_environment "$rc" read)" = '[]' ]
    edit_environment "$rc" add personal
    [ "$(edit_environment "$rc" read)" = '["personal"]' ]
}

@test "only symlink targets owned by the exact profile are selected" {
    run profile_symlink_targets /profile/mise.personal.toml <<'JSON'
{"files":[
    {"target":"~/.gitconfig","mode":"symlink","origin":{"config":"/profile/mise.personal.toml"}},
    {"target":"~/.config/example","mode":"symlink-each","origin":{"config":"/profile/mise.personal.toml"}},
    {"target":"~/.copy","mode":"copy","origin":{"config":"/profile/mise.personal.toml"}},
    {"target":"~/.zshrc","mode":"symlink","origin":{"config":"/base/mise.toml"}}
]}
JSON
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf '%s\n' '~/.gitconfig' '~/.config/example')" ]
}

@test "invalid removal status fails closed" {
    run profile_symlink_targets /profile/mise.personal.toml <<<'{}'
    [ "$status" -ne 0 ]
}

@test "credential setup writes to machine-local Git config, not profile identity" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    unset GIT_CONFIG_GLOBAL
    confirm() { return 0; }
    run_step() {
        [ "$1" = '--sensitive' ] || return 1
        shift 2
        [ "$*" = "env GIT_CONFIG_GLOBAL=$XDG_CONFIG_HOME/git/config gh auth setup-git --hostname github.com" ] || return 1
        touch "$XDG_CONFIG_HOME/git/config"
    }
    configure_github_credentials
    [ -f "$XDG_CONFIG_HOME/git/config" ]
}

@test "declined credential setup does not create a config directory" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    unset GIT_CONFIG_GLOBAL
    confirm() { return 1; }
    configure_github_credentials
    [ ! -e "$XDG_CONFIG_HOME/git" ]
}

@test "credential setup refuses a symlinked config" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    unset GIT_CONFIG_GLOBAL
    mkdir -p "$XDG_CONFIG_HOME/git"
    touch "$BATS_TEST_TMPDIR/identity"
    ln -s "$BATS_TEST_TMPDIR/identity" "$XDG_CONFIG_HOME/git/config"
    confirm() { touch "$BATS_TEST_TMPDIR/prompted"; return 0; }
    configure_github_credentials
    [ ! -e "$BATS_TEST_TMPDIR/prompted" ]
    [ ! -s "$BATS_TEST_TMPDIR/identity" ]
}
