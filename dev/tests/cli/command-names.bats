#!/usr/bin/env bats

@test "lint enforces kebab-case for tracked base and module comma commands" {
    repo="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$repo/dev/scripts" "$repo/dev/lib" "$repo/src/bin" "$repo/src/modules/example/bin"
    git -C "$repo" init -q
    cp "$BATS_TEST_DIRNAME/../../scripts/lint.sh" "$repo/dev/scripts/"
    cp "$BATS_TEST_DIRNAME/../../lib/shell-files.sh" "$repo/dev/lib/"
    touch "$repo/src/bin/,valid-name" "$repo/src/modules/example/bin/,also-valid"
    git -C "$repo" add src
    run bash "$repo/dev/scripts/lint.sh"
    [ "$status" -eq 0 ]

    touch "$repo/src/bin/,badName" "$repo/src/modules/example/bin/,bad_name"
    git -C "$repo" add src
    run bash "$repo/dev/scripts/lint.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *'src/bin/,badName'* ]]
    [[ "$output" == *'src/modules/example/bin/,bad_name'* ]]
}
