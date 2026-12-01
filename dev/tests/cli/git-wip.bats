#!/usr/bin/env bats

setup() {
    export PATH="$BATS_TEST_DIRNAME/../../../src/bin:$PATH"
    cd "$BATS_TEST_TMPDIR"
    git init -q
    git config user.name Tester
    git config user.email tester@example.com
    printf 'old\n' > README.md
    git add README.md
    git commit -qm initial
}

@test "WIP commit includes description and line counts" {
    printf 'new\n' > README.md
    run ,git-save-wip 'Before refactoring'
    [ "$status" -eq 0 ]
    [[ "$(git log -1 --format=%s)" == WIP:*' - Before refactoring' ]]
    [[ "$(git log -1 --format=%b)" == *'README.md +1/-1'* ]]
}

@test "snapshot retains checkpoint without advancing branch" {
    before=$(git rev-parse HEAD)
    printf 'new\n' > README.md
    run ,git-snapshot
    [ "$status" -eq 0 ]
    [ "$(git rev-parse HEAD)" = "$before" ]
    [ "$(cat README.md)" = new ]
    [ -n "$(git for-each-ref refs/wip)" ]
}
