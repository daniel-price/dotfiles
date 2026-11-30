#!/usr/bin/env bats

setup() {
  BOOTSTRAP="$BATS_TEST_DIRNAME/../../../src/bin/,bootstrap"
}

@test "bootstrap help is available without provisioning" {
  for flag in -h --help; do
    run "$BOOTSTRAP" "$flag"
    [ "$status" -eq 0 ]
    [[ "$output" == *'Usage: ,bootstrap'* ]]
  done
}

@test "bootstrap rejects unexpected options" {
  run "$BOOTSTRAP" --unknown
  [ "$status" -ne 0 ]
  [[ "$output" == *'Unknown argument'* ]]
}

@test "bootstrap rejects extra help arguments" {
  run "$BOOTSTRAP" --help extra
  [ "$status" -ne 0 ]
  [[ "$output" == *'Unexpected extra argument'* ]]
}

@test "concise command output preserves diagnostics and exit status" {
  run bash -c 'source "$1"; DOTFILES_VERBOSE=false; run_concise bash -c "echo routine; echo WARNING: example; exit 0"' _ "$BATS_TEST_DIRNAME/../../../src/lib/common.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARNING: example"* ]]
  [[ "$output" != *routine* ]]
  run bash -c 'source "$1"; DOTFILES_VERBOSE=false; run_concise bash -c "echo failed; exit 7"' _ "$BATS_TEST_DIRNAME/../../../src/lib/common.sh"
  [ "$status" -eq 7 ]
  [[ "$output" == *failed* ]]
  run bash -c 'source "$1"; DOTFILES_VERBOSE=true; run_concise echo routine' _ "$BATS_TEST_DIRNAME/../../../src/lib/common.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *routine* ]]
}

@test "profiles help documents verbose mode" {
  run "$BATS_TEST_DIRNAME/../../../src/bin/,profiles" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *'--verbose'* ]]
}

@test "profiles share private step logging without bootstrap log names" {
  run env XDG_STATE_HOME="$BATS_TEST_TMPDIR/state" bash -c '
    unset DOTFILES_LOG_FILE
    source "$1/src/lib/common.sh"
    source "$1/src/lib/logging.sh"
    DOTFILES_LOG_SCOPE=profiles
    DOTFILES_VERBOSE=false
    logging_init && run_step "Updating profile personal" echo routine-output &&
      [[ "$DOTFILES_LOG_FILE" == "$XDG_STATE_HOME"/dotfiles/logs/profiles-* ]] &&
      grep -q routine-output "$DOTFILES_LOG_FILE"
  ' _ "$BATS_TEST_DIRNAME/../../.."
  [ "$status" -eq 0 ]
  [[ "$output" == *"✓ Updating profile personal"* ]]
  [[ "$output" != *routine-output* ]]
}
