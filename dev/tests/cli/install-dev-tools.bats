#!/usr/bin/env bats

setup() {
  repo="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$repo/dev/scripts" "$BATS_TEST_TMPDIR/logs"
  git -C "$repo" init -q
  cp "$BATS_TEST_DIRNAME/../../scripts/install-dev-tools.sh" "$repo/dev/scripts/"
  export TRACE="$BATS_TEST_TMPDIR/trace"
  export TMPDIR="$BATS_TEST_TMPDIR/logs"
  cat >"$repo/dev/scripts/run-mise.sh" <<'SH'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >>"$TRACE"
[[ "$*" == install && "$MISE_VERBOSE" == 1 && -n "$RUST_BACKTRACE" ]] || exit 99
echo detailed-stdout
echo detailed-stderr >&2
exit "${INSTALL_STATUS:-0}"
SH
  chmod +x "$repo/dev/scripts/run-mise.sh"
}

@test "successful installation suppresses diagnostics and runs once" {
  run env INSTALL_STATUS=0 bash "$repo/dev/scripts/install-dev-tools.sh" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *'✓ Installing development tools'* ]]
  [[ "$output" != *detailed-stdout* ]]
  [[ "$output" != *detailed-stderr* ]]
  [ "$(cat "$TRACE")" = install ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "failed installation prints both streams and preserves the first exit status" {
  run env INSTALL_STATUS=17 bash "$repo/dev/scripts/install-dev-tools.sh" </dev/null
  [ "$status" -eq 17 ]
  [[ "$output" == *'failed (exit 17)'* ]]
  [[ "$output" == *detailed-stdout* ]]
  [[ "$output" == *detailed-stderr* ]]
  [[ "$output" != *'Skipping optional Git-hook setup'* ]]
  [ "$(cat "$TRACE")" = install ]
  [ -z "$(ls -A "$TMPDIR")" ]
}
