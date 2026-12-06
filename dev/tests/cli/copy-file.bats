#!/usr/bin/env bats

setup() {
  COPY_FILE="$BATS_TEST_DIRNAME/../../../src/bin/,copyFile"
  MOCK_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir "$MOCK_BIN"
  export CLIPBOARD="$BATS_TEST_TMPDIR/clipboard"
  printf '#!/bin/bash\nprintf "Darwin\\n"\n' > "$MOCK_BIN/uname"
  printf '#!/bin/bash\ncat > "$CLIPBOARD"\n' > "$MOCK_BIN/pbcopy"
  chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/pbcopy"
  export PATH="$MOCK_BIN:$PATH"
}

@test ",copyFile copies exact contents of a path with spaces" {
  file="$BATS_TEST_TMPDIR/file with spaces.txt"
  printf 'first\nsecond without newline' > "$file"
  run "$COPY_FILE" "$file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$file" "$CLIPBOARD"
}

@test ",copyFile copies an empty file" {
  file="$BATS_TEST_TMPDIR/empty"
  : > "$file"
  run "$COPY_FILE" "$file"
  [ "$status" -eq 0 ]
  cmp "$file" "$CLIPBOARD"
}

@test ",copyFile rejects missing files and directories without changing clipboard" {
  printf 'previous' > "$CLIPBOARD"
  run "$COPY_FILE" "$BATS_TEST_TMPDIR/missing"
  [ "$status" -ne 0 ]
  [[ "$output" == *'not a readable regular file'* ]]
  run "$COPY_FILE" "$BATS_TEST_TMPDIR"
  [ "$status" -ne 0 ]
  [ "$(cat "$CLIPBOARD")" = previous ]
}

@test ",copyFile validates arguments and supports help" {
  run "$COPY_FILE"
  [ "$status" -eq 2 ]
  run "$COPY_FILE" a b
  [ "$status" -eq 2 ]
  run "$COPY_FILE" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *'Usage: ,copyFile FILE'* ]]
  [ ! -e "$CLIPBOARD" ]
}

@test ",copyFile propagates clipboard backend failures" {
  printf '#!/bin/bash\nexit 9\n' > "$MOCK_BIN/pbcopy"
  file="$BATS_TEST_TMPDIR/file"
  : > "$file"
  run "$COPY_FILE" "$file"
  [ "$status" -eq 9 ]
}
