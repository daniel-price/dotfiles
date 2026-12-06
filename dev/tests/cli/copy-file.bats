#!/usr/bin/env bats

setup() {
  COPY_FILE="$BATS_TEST_DIRNAME/../../../src/bin/,copy-from-path"
  MOCK_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir "$MOCK_BIN"
  export CLIPBOARD="$BATS_TEST_TMPDIR/clipboard"
  printf '#!/bin/bash\nprintf "Darwin\\n"\n' > "$MOCK_BIN/uname"
  printf '#!/bin/bash\ncat > "$CLIPBOARD"\n' > "$MOCK_BIN/pbcopy"
  chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/pbcopy"
  export PATH="$MOCK_BIN:$PATH"
}

@test ",copy-from-path copies exact contents of a path with spaces" {
  file="$BATS_TEST_TMPDIR/file with spaces.txt"
  printf 'first\nsecond without newline' > "$file"
  run "$COPY_FILE" "$file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$file" "$CLIPBOARD"
}

@test ",copy-from-path copies an empty file" {
  file="$BATS_TEST_TMPDIR/empty"
  : > "$file"
  run "$COPY_FILE" "$file"
  [ "$status" -eq 0 ]
  cmp "$file" "$CLIPBOARD"
}

@test ",copy-from-path rejects missing files and directories without changing clipboard" {
  printf 'previous' > "$CLIPBOARD"
  run "$COPY_FILE" "$BATS_TEST_TMPDIR/missing"
  [ "$status" -ne 0 ]
  [[ "$output" == *'not a readable regular file'* ]]
  run "$COPY_FILE" "$BATS_TEST_TMPDIR"
  [ "$status" -ne 0 ]
  [ "$(cat "$CLIPBOARD")" = previous ]
}

@test ",copy-from-path validates arguments and supports help" {
  run "$COPY_FILE" a b
  [ "$status" -eq 2 ]
  run "$COPY_FILE" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *'Usage: ,copy-from-path [FILE | --last]'* ]]
  [ ! -e "$CLIPBOARD" ]
}

@test ",copy-from-path propagates clipboard backend failures" {
  printf '#!/bin/bash\nexit 9\n' > "$MOCK_BIN/pbcopy"
  file="$BATS_TEST_TMPDIR/file"
  : > "$file"
  run "$COPY_FILE" "$file"
  [ "$status" -eq 9 ]
}

mock_scrollback() {
  export SCROLLBACK="$BATS_TEST_TMPDIR/scrollback"
  export ZELLIJ=1 ZELLIJ_PANE_ID=7
  printf '#!/bin/bash\ncat "$SCROLLBACK"\n' > "$MOCK_BIN/zellij"
  chmod +x "$MOCK_BIN/zellij"
}

@test "one detected file is copied automatically, ignoring missing files and directories" {
  mock_scrollback
  file="$BATS_TEST_TMPDIR/file with spaces.txt"
  printf 'contents' > "$file"
  printf 'Log: "%s"\nMissing: %s/missing\nDirectory: %s\n' "$file" "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR" > "$SCROLLBACK"
  run "$COPY_FILE"
  [ "$status" -eq 0 ]
  cmp "$file" "$CLIPBOARD"
}

@test "--last selects the newest readable path including diagnostic line numbers" {
  mock_scrollback
  printf old > "$BATS_TEST_TMPDIR/old"
  printf new > "$BATS_TEST_TMPDIR/new"
  printf '%s/old\n%s/new:42:3\n%s/missing\n' "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR" > "$SCROLLBACK"
  run "$COPY_FILE" --last
  [ "$status" -eq 0 ]
  [ "$(cat "$CLIPBOARD")" = new ]
}

@test "multiple distinct paths are offered newest first and cancellation preserves the clipboard" {
  mock_scrollback
  printf old > "$BATS_TEST_TMPDIR/old"
  printf new > "$BATS_TEST_TMPDIR/new"
  printf '%s/old\n%s/new\n%s/new\n' "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR" > "$SCROLLBACK"
  export CHOICES="$BATS_TEST_TMPDIR/choices"
  printf '#!/bin/bash\ncat > "$CHOICES"\nsed -n "2p" "$CHOICES"\n' > "$MOCK_BIN/gum"
  chmod +x "$MOCK_BIN/gum"
  run "$COPY_FILE"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLIPBOARD")" = old ]
  [ "$(cat "$CHOICES")" = "$(printf '%s/new\n%s/old' "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR")" ]
  printf '#!/bin/bash\ncat >/dev/null\nexit 130\n' > "$MOCK_BIN/gum"
  run "$COPY_FILE"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLIPBOARD")" = old ]
}

@test "no detected path and unavailable scrollback fail without changing the clipboard" {
  mock_scrollback
  printf 'no paths\n' > "$SCROLLBACK"
  printf previous > "$CLIPBOARD"
  run "$COPY_FILE"
  [ "$status" -eq 1 ]
  [[ "$output" == *'no readable file paths'* ]]
  unset ZELLIJ ZELLIJ_PANE_ID ZELLIJ_ORIGIN_PANE_ID
  run "$COPY_FILE" --last
  [ "$status" -eq 1 ]
  [[ "$output" == *'supply FILE explicitly'* ]]
  [ "$(cat "$CLIPBOARD")" = previous ]
}
