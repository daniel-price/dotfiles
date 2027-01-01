#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() {
    local mode=${1:-} patch=${2:?Missing candidate patch} file hash branch
    case "$mode" in
    regular | security) ;;
    *) return 2 ;;
    esac
    cd "$ROOT"
    git apply --check "$patch"
    git apply "$patch"
    [[ -z "$(git ls-files --others --exclude-standard)" ]] || return 1
    while IFS= read -r file; do
        case "$file" in
        src/homebrew/pins.json | src/homebrew/Formula/zsh.rb | src/homebrew/Casks/ghostty.rb | src/homebrew/Casks/bitwarden.rb) ;;
        *)
            printf 'Unexpected candidate file: %s\n' "$file" >&2
            return 1
            ;;
        esac
    done < <(git diff --name-only)
    git diff --check
    git diff --quiet && return 0
    hash=$(git hash-object "$patch")
    branch="automation/brew-$mode-${hash:0:12}"
    if [[ -n "$(gh pr list --head "$branch" --state all --json number --jq '.[].number')" ]]; then
        return 0
    fi
    # Never overwrite a previous proposal or reviewer's changes.
    if [[ -n "$(git ls-remote --heads origin "refs/heads/$branch")" ]]; then
        printf 'Candidate branch already exists: %s\n' "$branch" >&2
        return 1
    fi
    git add -- src/homebrew
    git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
        commit -m "Update reviewed Homebrew $mode pins"
    git push origin "HEAD:refs/heads/$branch"
    gh pr create --base main --head "$branch" --title "Update reviewed Homebrew $mode pins" \
        --body 'Reviewed upstream tap recipes at immutable commits. Exact installations passed on disposable Apple Silicon and Intel macOS CI runners. Review version, checksums and recipe changes before merging. Test on a disposable Mac with bootstrap --no-update; decline once, then approve and verify a second run is unchanged. No automatic merge.'
}

main "$@"
