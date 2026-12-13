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

@test "AWS signing key contains exactly the reviewed public key" {
    local key="$aws_dir/aws-session-manager-public-key.asc"
    # Pin the entire file too. GnuPG can ignore data after an armour block.
    local digest
    digest=$(python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())' <"$key")
    [ "$digest" = a3f416fb990bc804b8f92ec3d1beaf43c635d86b20fcc69a94055a59112591b4 ]
    [ "$(head -n 1 "$key")" = "-----BEGIN PGP PUBLIC KEY BLOCK-----" ]
}

@test "Linux Session Manager key matches the AWS fingerprint and has no secret keys" {
    [[ $(uname -s) == Linux ]] || skip "Linux installer only"
    local key="$aws_dir/aws-session-manager-public-key.asc"
    local records
    mkdir -m 700 gnupg
    records=$(gpg --no-options --batch --homedir "$PWD/gnupg" --with-colons --show-keys "$key")
    [ "$(awk -F: '$1 == "fpr" {print $10}' <<<"$records")" = 7959637124CE093AD501D47A2C4D4AFF6F6757EE ]
    [ "$(awk -F: '$1 ~ /^(pub|sub|sec|ssb)$/ {print $1}' <<<"$records")" = pub ]
}
