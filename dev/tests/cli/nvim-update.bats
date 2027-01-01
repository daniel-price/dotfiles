#!/usr/bin/env bats

setup() {
  UPDATE="$BATS_TEST_DIRNAME/../../../src/bin/,nvim-update"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.config/nvim" "$BATS_TEST_TMPDIR/bin"
  export HOME="$(cd "$HOME" && pwd -P)"
  config="$HOME/.config/nvim"
  git -C "$config" init -q -b main
  git -C "$config" config user.name Test
  git -C "$config" config user.email test@example.invalid
  printf '{}\n' > "$config/lazy-lock.json"
  git -C "$config" add lazy-lock.json
  git -C "$config" -c commit.gpgsign=false commit -q -m initial
  git -C "$config" remote add origin https://github.com/daniel-price/lazyvim.git
  cat > "$BATS_TEST_TMPDIR/bin/mise" <<'MISE'
#!/usr/bin/env bash
exit 0
MISE
  chmod +x "$BATS_TEST_TMPDIR/bin/mise"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "update has a read-only help path" {
  run "$UPDATE" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *'Usage: ,nvim-update'* ]]
}

@test "update refuses a foreign Neovim directory" {
  rm -rf "$config/.git"
  run "$UPDATE"
  [ "$status" -ne 0 ]
  [[ "$output" == *'not the expected Git checkout'* ]]
}

@test "update refuses an unexpected origin" {
  git -C "$config" remote set-url origin https://example.invalid/other.git
  run "$UPDATE"
  [ "$status" -ne 0 ]
  [[ "$output" == *'Unexpected LazyVim origin'* ]]
}

@test "update refuses uncommitted changes" {
  echo '# local change' >> "$config/lazy-lock.json"
  run "$UPDATE"
  [ "$status" -ne 0 ]
  [[ "$output" == *'uncommitted changes'* ]]
}

@test "update refuses non-main branches" {
  git -C "$config" switch -q -c feature/test
  run "$UPDATE"
  [ "$status" -ne 0 ]
  [[ "$output" == *'must be on main'* ]]
}

@test "update cannot proceed on redirected stdin" {
  run "$UPDATE"
  [ "$status" -eq 0 ]
  [[ "$output" == *'No changes made'* ]]
  [ -z "$(git -C "$config" status --porcelain --untracked-files=all)" ]
  [ "$(git -C "$config" rev-list --count HEAD)" -eq 1 ]
}

@test "headless parser checks await updates and reject incompatible queries" {
  run nvim --headless -u NONE -l "$BATS_TEST_DIRNAME/../nvim-parsers.lua" "$BATS_TEST_DIRNAME/../../../src/lib/nvim-parsers.lua"
  [ "$status" -eq 0 ]
  [[ "$output" == *'Tree-sitter parser scenarios passed'* ]]
}

@test "query validation failure restores lockfile and parsers without pushing" {
  [[ "$(uname -s)" == Linux ]] || skip "requires util-linux script"
  remote="$BATS_TEST_TMPDIR/remote.git"
  git clone -q --bare "$config" "$remote"
  git -C "$config" remote set-url origin "$remote"
  # Keep the real local fetch/push target while presenting the expected origin
  # only to the checkout validation step.
  export REAL_GIT="$(command -v git)"
  export TEST_CONFIG="$config"
  export TRACE="$BATS_TEST_TMPDIR/trace"
  cat > "$BATS_TEST_TMPDIR/bin/git" <<'GIT'
#!/usr/bin/env bash
if [[ "$*" == "-C $TEST_CONFIG remote get-url origin" ]]; then
  echo https://github.com/daniel-price/lazyvim.git
  exit 0
fi
if [[ "$*" == "-C $TEST_CONFIG push origin main" ]]; then
  echo push >> "$TRACE"
fi
exec "$REAL_GIT" "$@"
GIT
  cat > "$BATS_TEST_TMPDIR/bin/mise" <<'MISE'
#!/usr/bin/env bash
if [[ "$*" == *"Lazy! update"* ]]; then
  echo update >> "$TRACE"
  printf '{"changed":true}\n' > "$TEST_CONFIG/lazy-lock.json"
elif [[ "$*" == *"Lazy! restore"* ]]; then
  echo restore >> "$TRACE"
elif [[ -n "${DOTFILES_NVIM_PARSER_MODE:-}" ]]; then
  echo "$DOTFILES_NVIM_PARSER_MODE" >> "$TRACE"
  if [[ "$DOTFILES_NVIM_PARSER_MODE" == verify ]] && ! grep -qx restore "$TRACE"; then
    exit 1
  fi
fi
exit 0
MISE
  chmod +x "$BATS_TEST_TMPDIR/bin/git" "$BATS_TEST_TMPDIR/bin/mise"
  run bash -c 'printf y | script -q -e -c "$1" /dev/null' _ "$UPDATE"
  [ "$status" -ne 0 ]
  [[ "$output" == *'Neovim validation failed; nothing pushed.'* ]]
  [ "$(cat "$TRACE")" = "$(printf 'update\nsync\nverify\nrestore\nsync\nverify')" ]
  [ "$(cat "$config/lazy-lock.json")" = '{}' ]
  [ -z "$(git -C "$config" status --porcelain)" ]
  [ "$(git -C "$config" rev-list --count HEAD)" -eq 1 ]
}
