#!/usr/bin/env bats

setup() {
  export PATH="$BATS_TEST_DIRNAME/../../../src/bin:$PATH"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_CONFIG_GLOBAL="$BATS_TEST_DIRNAME/../../../src/home/.config/git/config"
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
  git init -q --bare --initial-branch=trunk "$BATS_TEST_TMPDIR/origin"
  git init -q --initial-branch=trunk "$BATS_TEST_TMPDIR/repo"
  cd "$BATS_TEST_TMPDIR/repo"
  printf 'initial\n' >"tracked file.txt"
  git add .
  git commit -qm initial
  git remote add origin "$BATS_TEST_TMPDIR/origin"
  git push -qu origin trunk
  git remote set-head origin trunk
  git switch -qc topic
}

@test "commit aliases stage changes and amend messages" {
  printf 'second\n' >>"tracked file.txt"
  git acm "second commit"
  [ "$(git log -1 --format=%s)" = "second commit" ]
  printf 'third\n' >>"tracked file.txt"
  git aca
  [ "$(git show HEAD:'tracked file.txt')" = $'initial\nsecond\nthird' ]
  git amend "amended message"
  [ "$(git log -1 --format=%s)" = "amended message" ]
}

@test "search, alias listing and recent branch aliases work" {
  run git find "TRACKED FILE"
  [ "$status" -eq 0 ]
  [ "$output" = "tracked file.txt" ]
  run git la
  [ "$status" -eq 0 ]
  [[ "$output" == *alias.rbih* ]]
  run git lb
  [ "$status" -eq 0 ]
  [[ "$output" == *"topic - initial"* ]]
  run git searchDiffLog initial
  [ "$status" -eq 0 ]
  [[ "$output" == *initial* ]]
}

@test "diff and rebase use the remote default branch, not a hardcoded main" {
  [ "$(git default-branch)" = origin/trunk ]
  printf 'topic change\n' >>"tracked file.txt"
  git acm "topic change"
  run git dm
  [ "$status" -eq 0 ]
  [[ "$output" == *"+topic change"* ]]
  git switch -q trunk
  printf 'upstream\n' >upstream.txt
  git acm upstream
  git push -q origin trunk
  git switch -q topic
  git rbom
  [ -f upstream.txt ]
  GIT_SEQUENCE_EDITOR=: git rbih 1
  run git rbih invalid
  [ "$status" -eq 2 ]
  git symbolic-ref --delete refs/remotes/origin/HEAD
  run git dm
  [ "$status" -ne 0 ]
  [[ "$output" == *"Default branch unknown"* ]]
}

@test "push and PR aliases use the current branch and gh CLI" {
  git p
  git --git-dir="$BATS_TEST_TMPDIR/origin" show-ref --verify refs/heads/topic
  mkdir "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/gh" <<'SH'
#!/bin/sh
printf '%s\n' "$*"
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  run git pu
  [ "$status" -eq 0 ]
  [[ "$output" == *"pr create --web"* ]]
  [ "$(git rev-parse --abbrev-ref '@{upstream}')" = origin/topic ]
  run git pr
  [ "$status" -eq 0 ]
  [ "$output" = "pr view --web" ]
}

@test "legacy portable Git aliases work without machine-specific dependencies" {
  [ "$(git currentBranch)" = topic ]
  printf 'new\n' >new.txt
  git aacm "add new file"
  [ "$(git log -1 --format=%s)" = "add new file" ]
  printf 'change\n' >>new.txt
  run git dp
  [ "$status" -eq 0 ]
  [[ "$output" == *"+change"* ]]
  [ "$(git config alias.plo)" = "pull origin" ]
}

@test "delta pager and interactive filter fall back when delta is missing" {
  [ "$(git config delta.features)" = decorations ]
  [ "$(git config delta.navigate)" = true ]
  mkdir "$BATS_TEST_TMPDIR/fallback-bin"
  ln -s "$(command -v cat)" "$BATS_TEST_TMPDIR/fallback-bin/cat"
  pager=$(git config core.pager)
  filter=$(git config interactive.diffFilter)
  run env PATH="$BATS_TEST_TMPDIR/fallback-bin" /bin/sh -c "$pager" <<<plain
  [ "$status" -eq 0 ]
  [ "$output" = plain ]
  run env PATH="$BATS_TEST_TMPDIR/fallback-bin" /bin/sh -c "$filter" <<<plain
  [ "$status" -eq 0 ]
  [ "$output" = plain ]
}

@test "main and master save topic work and sync the local default branch" {
  git branch -D trunk
  for alias_name in main master; do
    echo "$alias_name" >work
    git "$alias_name"
    [ "$(git branch --show-current)" = trunk ]
    [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/trunk)" ]
    [ "$(git show topic:work)" = "$alias_name" ]
    git commit -qm local --allow-empty
    git switch -q topic
  done
}

@test "rsom keeps staged and unstaged changes while rhom discards both" {
  echo committed >work
  git acm committed
  echo edited >>work
  git rsom
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/trunk)" ]
  [ "$(git show :work)" = committed ]
  grep -q edited work
  git rhom
  [ "$(git branch --show-current)" = topic ]
  [ ! -e work ]
  [ -z "$(git status --porcelain)" ]
}

@test "failed fetch stops main before saving or switching" {
  git remote set-url origin "$BATS_TEST_TMPDIR/missing"
  echo pending >work
  run git main
  [ "$status" -ne 0 ]
  [ "$(git branch --show-current)" = topic ]
  [ "$(git status --porcelain)" = "?? work" ]
}
