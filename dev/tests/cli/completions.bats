#!/usr/bin/env bats

setup() {
  SRC="$BATS_TEST_DIRNAME/../../../src"
  export PATH="$SRC/bin:$PATH"
}

@test "argc suggests only relevant dotfiles flags" {
  run argc --argc-compgen bash "" ,dotfiles bootstrap --
  [ "$status" -eq 0 ]
  [[ "$output" == *--no-update* && "$output" == *--verbose* && "$output" != *--apply* ]]
  run argc --argc-compgen zsh "" ,dotfiles cleanup --
  [ "$status" -eq 0 ]
  [[ "$output" == *--apply* && "$output" == *--login-shell* && "$output" != *--no-update* ]]
}

@test "the generated help command forwards to each handler" {
  for subcommand in bootstrap profiles modules cleanup; do
    run ,dotfiles help "$subcommand"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: ,dotfiles $subcommand"* ]]
  done
}

@test "Bash discovers new annotated commands without running them" {
  mkdir "$BATS_TEST_TMPDIR"/{bin,lib}
  cp "$SRC/lib/completions.sh" "$BATS_TEST_TMPDIR/lib/"
  printf '# @describe Example\nexit 42\n' >"$BATS_TEST_TMPDIR/bin/,example"
  chmod +x "$BATS_TEST_TMPDIR/bin/,example"
  run bash -c 'source "$1" && complete -p ,example' _ "$BATS_TEST_TMPDIR/lib/completions.sh"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "Zsh registers annotated commands and preserves manual completions" {
  command -v zsh >/dev/null || skip "Zsh is not installed"
  run zsh -fc '
    autoload -Uz compinit
    compinit -D
    source "$1"
    [[ -n ${_comps[,dotfiles]} && -n ${_comps[,uuid]} && ${_comps[,repeat]} == _dotfiles_repeat ]]
  ' _ "$SRC/home/.config/zsh/completions.zsh"
  [ "$status" -eq 0 ]
}

@test "Zsh offers descriptions for both help spellings" {
  run argc --argc-compgen zsh "" ,dotfiles -
  [ "$status" -eq 0 ]
  [[ "$output" == *"--help:Show available commands and options"* ]]
  [[ "$output" == *"-h:Show available commands and options"* ]]
}
