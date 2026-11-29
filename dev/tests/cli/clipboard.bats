#!/usr/bin/env bats

setup() {
  source "$BATS_TEST_DIRNAME/../../../src/lib/clipboard.sh"
  MOCK_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir "$MOCK_BIN"
  unset WAYLAND_DISPLAY DISPLAY
}

copy_with_mocks() {
  PATH="$MOCK_BIN" clipboard_copy "$@"
}

mock_backend() {
  printf '#!/bin/bash\nprintf "%%s:%%s\\n" "${0##*/}" "$*"\nwhile IFS= read -r line || [[ -n "$line" ]]; do printf "%%s\\n" "$line"; done\n' > "$MOCK_BIN/$1"
  /bin/chmod +x "$MOCK_BIN/$1"
}

@test "macOS uses pbcopy and forwards stdin" {
  mock_backend pbcopy
  run copy_with_mocks macos <<< $'first\nsecond'
  [ "$status" -eq 0 ]
  [ "$output" = $'pbcopy:\nfirst\nsecond' ]
}

@test "Wayland is preferred when both displays are available" {
  mock_backend wl-copy
  mock_backend xclip
  export WAYLAND_DISPLAY=wayland-0 DISPLAY=:0
  run copy_with_mocks debian <<< 'example'
  [ "$status" -eq 0 ]
  [ "$output" = $'wl-copy:\nexample' ]
}

@test "X11 uses the clipboard selection" {
  mock_backend xclip
  export DISPLAY=:0
  run copy_with_mocks debian <<< 'example'
  [ "$status" -eq 0 ]
  [ "$output" = $'xclip:-selection clipboard\nexample' ]
}

@test "Wayland can fall back to X11 when wl-copy is missing" {
  mock_backend xclip
  export WAYLAND_DISPLAY=wayland-0 DISPLAY=:0
  run copy_with_mocks debian <<< 'example'
  [ "$status" -eq 0 ]
  [ "$output" = $'xclip:-selection clipboard\nexample' ]
}

@test "headless Linux reports no usable clipboard" {
  mock_backend wl-copy
  mock_backend xclip
  run copy_with_mocks debian
  [ "$status" -eq 127 ]
  [[ "$output" == *'no usable clipboard backend'* ]]
}

@test "missing macOS backend reports an error" {
  run copy_with_mocks macos
  [ "$status" -eq 127 ]
  [[ "$output" == *'pbcopy is unavailable'* ]]
}

@test "unsupported platforms fail clearly" {
  run copy_with_mocks other
  [ "$status" -eq 1 ]
  [[ "$output" == *'unsupported platform'* ]]
}

@test "clipboard backend failure is propagated" {
  printf '#!/bin/bash\nexit 9\n' > "$MOCK_BIN/pbcopy"
  /bin/chmod +x "$MOCK_BIN/pbcopy"
  run copy_with_mocks macos
  [ "$status" -eq 9 ]
}
