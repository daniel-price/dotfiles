#!/usr/bin/env bats

setup() {
  NOTIFY="$BATS_TEST_DIRNAME/../../../src/bin/,notify"
  MOCK_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir "$MOCK_BIN"
  export CAPTURE="$BATS_TEST_TMPDIR/args"
  export MOCK_KERNEL=Darwin
  export PATH="$MOCK_BIN:$PATH"
  printf '#!/bin/bash\nprintf "%%s\\n" "$MOCK_KERNEL"\n' > "$MOCK_BIN/uname"
  for backend in notify-send osascript; do
    printf '#!/bin/bash\nprintf "%%s\\0" "$@" > "$CAPTURE"\n' > "$MOCK_BIN/$backend"
  done
  chmod +x "$MOCK_BIN/"*
}

@test ",notify passes literal title and message to macOS AppleScript" {
  title='--title "quoted"'
  message=$'first line\nsecond line \\ $HOME'
  run "$NOTIFY" "$title" "$message"
  [ "$status" -eq 0 ]
  printf '%s\0' -e 'on run argv
    display notification (item 2 of argv) with title (item 1 of argv)
end run' -- "$title" "$message" > "$BATS_TEST_TMPDIR/expected"
  cmp "$BATS_TEST_TMPDIR/expected" "$CAPTURE"
}

@test ",notify forwards literal arguments to Linux notify-send" {
  if [[ ! -r /etc/os-release && ! -r /usr/lib/os-release ]]; then
    skip "Linux distribution metadata unavailable"
  fi
  export MOCK_KERNEL=Linux
  title='--title "quoted"'
  message=$'first line\nsecond line'
  run "$NOTIFY" "$title" "$message"
  [ "$status" -eq 0 ]
  printf '%s\0' -- "$title" "$message" > "$BATS_TEST_TMPDIR/expected"
  cmp "$BATS_TEST_TMPDIR/expected" "$CAPTURE"
}

@test ",notify validates arguments and supports help" {
  run "$NOTIFY"
  [ "$status" -eq 2 ]
  run "$NOTIFY" title
  [ "$status" -eq 2 ]
  run "$NOTIFY" title message extra
  [ "$status" -eq 2 ]
  run "$NOTIFY" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *'Usage: ,notify TITLE MESSAGE'* ]]
  [ ! -e "$CAPTURE" ]
}

@test ",notify propagates backend errors" {
  printf '#!/bin/bash\nexit 9\n' > "$MOCK_BIN/osascript"
  run "$NOTIFY" title message
  [ "$status" -eq 9 ]
}

@test ",notify rejects unsupported platforms" {
  export MOCK_KERNEL=FreeBSD
  run "$NOTIFY" title message
  [ "$status" -ne 0 ]
  [[ "$output" == *'Unsupported operating system'* ]]
  [ ! -e "$CAPTURE" ]
}
