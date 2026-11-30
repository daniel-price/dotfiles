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
