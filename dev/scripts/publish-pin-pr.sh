#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() {
    local mode=${1:-} file=src/mise.toml title branch hash remote body
    case "$mode" in
    regular) title='Update reviewed APT package pins' ;;
    security) title='Update Ubuntu security package pins' ;;
    *)
        printf 'Usage: %s regular|security\n' "$0" >&2
        return 2
        ;;
    esac
    cd "$ROOT"
    git diff --quiet -- "$file" && return 0
    [[ "$(git diff --name-only)" == "$file" ]] || {
        printf '%s\n' 'Refusing to publish unexpected file changes.' >&2
        return 1
    }
    git diff --check
    hash=$(git hash-object "$file")
    branch="automation/apt-$mode-${hash:0:12}"
    if [[ -n "$(gh pr list --head "$branch" --state all --json number --jq '.[].number')" ]]; then
        printf 'A pull request for these exact pins already exists (%s).\n' "$branch"
        return 0
    fi
    # Never force push or replace a previous reviewer's changes.
    remote=$(git ls-remote --heads origin "refs/heads/$branch")
    if [[ -z "$remote" ]]; then
        git add -- "$file"
        git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
            commit -m "$title"
        git push origin "HEAD:refs/heads/$branch"
    else
        git fetch origin "refs/heads/$branch"
        [[ "$(git rev-parse "FETCH_HEAD:$file")" == "$hash" &&
        "$(git diff --name-only HEAD FETCH_HEAD)" == "$file" ]] || {
            printf 'Existing branch %s has different pins; refusing to overwrite.\n' "$branch" >&2
            return 1
        }
    fi
    body=$(
        cat <<'BODY'
Generated from currently published Launchpad binaries. Ordinary releases must be at least seven days old; Ubuntu security-pocket publications are eligible immediately.

### Checks run
- `python3 dev/tests/apt-pin-updates.py`
- `git diff --check`
- `bash dev/scripts/check-apt-pins.sh` (exact mise installs in disposable Ubuntu 24.04 amd64 containers with Ubuntu and Pop!_OS Ubuntu mirror sources)

Live Pop!_OS desktop and macOS installations are not tested.

### Manual test
1. In a disposable Pop!_OS 24.04 amd64 VM with this branch checked out, run `bash src/bin/,dotfiles bootstrap --no-update` and approve the package plan. Expect only missing packages or older versions to change.
2. Compare installed versions with `apt-cache policy zsh lsof sqlite3 wl-clipboard libnotify-bin ghostty`. A newer installed version must be preserved.
3. Repeat bootstrap; expect no APT refresh if nothing is missing or older. Discard the VM.

Review and merge explicitly; updates are not auto-merged.
BODY
    )
    gh pr create --base main --head "$branch" --title "$title" --body "$body"
}

main "$@"
