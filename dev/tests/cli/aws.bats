#!/usr/bin/env bats

setup() {
    aws_dir="$BATS_TEST_DIRNAME/../../../src/modules/aws"
    export PATH="$BATS_TEST_TMPDIR:$aws_dir/bin:$PATH"
    cd "$BATS_TEST_TMPDIR"
    cat >aws <<'SCRIPT'
#!/usr/bin/env bash
case "$1" in
logs) echo "$*" ;;
lambda) echo 'https://example.invalid/layer' ;;
esac
SCRIPT
    chmod +x aws
}

@test "follow exactly the requested Lambda log group" {
    run ,lambda-logs example
    [ "$status" -eq 0 ]
    [ "$output" = "logs tail /aws/lambda/example --follow" ]
    run ,lambda-logs ../invalid
    [ "$status" -ne 0 ]
}

@test "download into a new directory and refuse overwrites" {
    cat >curl <<'SCRIPT'
#!/usr/bin/env bash
set -eu
grep -q 'example.invalid/layer' "${!#}"
while [[ $1 != --output ]]; do shift; done
cp fixture.zip "$2"
SCRIPT
    chmod +x curl
    python3 -c 'import zipfile; zipfile.ZipFile("fixture.zip", "w").writestr("hello", "fixture")'
    ,download-layer example 1 'test directory'
    [ "$(cat 'test directory/hello')" = fixture ]
    run ,download-layer example 1 'test directory'
    [ "$status" -ne 0 ]
}

@test "Linux installer rejects an invalid signature before calling sudo" {
    [[ $(uname -s) == Linux ]] || skip "Linux only"
    command -v session-manager-plugin >/dev/null && skip "Plugin already installed"
    printf '%s\n' '#!/usr/bin/env bash' 'echo invalid >"$4"' >curl
    printf '%s\n' '#!/usr/bin/env bash' 'touch "$BATS_TEST_TMPDIR/installed"' >sudo
    chmod +x curl sudo
    run bash -c 'echo y | script -qec "$1" /dev/null' _ "$aws_dir/install-session-manager.sh"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Invalid Session Manager signature"* ]]
    [ ! -e installed ]
}
