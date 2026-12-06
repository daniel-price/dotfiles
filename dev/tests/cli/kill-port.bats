#!/usr/bin/env bats

@test "kill-port rejects invalid ports" {
    for port in 0 65536 abc -1; do
        run "$BATS_TEST_DIRNAME/../../../src/bin/,kill-port" "$port"
        [ "$status" -eq 2 ]
    done
}

@test "kill-port refuses noninteractive termination" {
    mkdir "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\necho 12345\n' > "$BATS_TEST_TMPDIR/bin/lsof"
    chmod +x "$BATS_TEST_TMPDIR/bin/lsof"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    run "$BATS_TEST_DIRNAME/../../../src/bin/,kill-port" 8080
    [ "$status" -eq 1 ]
    [[ "$output" == *"Interactive confirmation required"* ]]
}
