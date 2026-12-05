#!/usr/bin/env bash

# Shared by format.sh and lint.sh; populate files with repository-relative paths.
select_shell_files() {
    local file
    files=("$@")
    if [[ ${#files[@]} -eq 0 ]]; then
        git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null
        while IFS= read -r -d '' file; do
            files+=("$file")
        done < <(git -C "$ROOT" ls-files -z -- '*.sh')
    fi
}
