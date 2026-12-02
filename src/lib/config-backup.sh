#!/usr/bin/env bash
# Recovery records for mise-managed configuration links, not Git commits.

config_backup_root() {
    printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/config-backups"
}

config_backup_safe_target() {
    local path=$1 parent
    [[ "$path" == "$HOME/"* && "$path" != *$'\n'* && "$path" != *$'\r'* &&
        "$path" != *$'\t'* && "$path" != */../* && "$path" != */./* &&
        "$path" != */.. && "$path" != */. && "$path" != *//* && "$path" != */ ]] || return 1
    parent=$(dirname "$path")
    while [[ "$parent" != "$HOME" ]]; do
        [[ ! -L "$parent" ]] || return 1
        parent=$(dirname "$parent")
    done
}

config_backup_begin() {
    local root
    root=$(config_backup_root)
    (
        umask 077
        mkdir -p -- "$root" &&
            [[ -d "$root" && ! -L "$root" && -O "$root" ]] &&
            chmod 700 "$root" &&
            mktemp -d "$root/run-$(date +%Y%m%d-%H%M%S).XXXXXX"
    )
}

# Save the recovery record before moving or creating anything. Adjacent
# backups preserve the original metadata and relative symlink semantics.
config_backup_record() {
    local run=$1 target=$2 backup=$3 entry
    config_backup_safe_target "$target" || return 1
    entry=$(mktemp -d "$run/entry.XXXXXX") || return 1
    (
        umask 077
        printf '%s\n' "$target" >"$entry/target" &&
            printf '%s\n' "$backup" >"$entry/backup"
    ) || return 1
    printf '%s\n' "$entry"
}

config_backup_applied() {
    local entry=$1 target=$2 link
    [[ -L "$target" ]] || return 1
    link=$(readlink "$target") || return 1
    (
        umask 077
        printf '%s\n' "$link" >"$entry/link.tmp" &&
            mv -- "$entry/link.tmp" "$entry/link"
    )
}

config_backup_can_restore() {
    local target=$1 entry=$2
    if [[ ! -e "$target" && ! -L "$target" ]]; then
        return 0
    fi
    [[ -L "$target" && -f "$entry/link" ]] &&
        [[ "$(readlink "$target")" == "$(cat "$entry/link")" ]]
}

config_backup_restore_run() {
    local run=$1 apply=$2 entry target backup failed=0 found=0
    [[ -d "$run" && ! -L "$run" && -O "$run" ]] || {
        report_error 'Backup run not found.'
        return 1
    }
    for entry in "$run"/entry.*; do
        [[ -d "$entry" && ! -L "$entry" ]] || continue
        found=1
        [[ ! -f "$entry/restored" ]] || continue
        if [[ ! -f "$entry/target" || ! -f "$entry/backup" ]]; then
            report_error "Incomplete backup record: $entry"
            failed=1
            continue
        fi
        target=$(cat "$entry/target")
        backup=$(cat "$entry/backup")
        if ! config_backup_safe_target "$target" ||
            { [[ -n "$backup" ]] && { [[ "$backup" != "$target".backup-* ]] || ! config_backup_safe_target "$backup"; }; }; then
            report_error "Unsafe recovery path: $target"
            failed=1
            continue
        fi
        if [[ -n "$backup" && ! -f "$backup" && ! -L "$backup" ]]; then
            report_error "Backup is missing; left untouched: $target"
            failed=1
            continue
        fi
        if ! config_backup_can_restore "$target" "$entry"; then
            report_error "Target changed or deployment was interrupted; left untouched: $target"
            failed=1
            continue
        fi
        if [[ -n "$backup" ]]; then
            printf 'Restore %s from %s\n' "$target" "$backup"
        else
            printf 'Remove newly created link %s\n' "$target"
        fi
        [[ "$apply" == true ]] || continue
        if ! confirm "Restore original state of $target?"; then
            failed=1
            continue
        fi
        # Check again after approval. Do not traverse a changed parent or link.
        if ! config_backup_safe_target "$target" || ! config_backup_can_restore "$target" "$entry" ||
            { [[ -n "$backup" ]] && [[ ! -f "$backup" && ! -L "$backup" ]]; }; then
            report_error "Target or backup changed; left untouched: $target"
            failed=1
            continue
        fi
        if [[ -L "$target" ]] && ! rm -- "$target"; then
            failed=1
            continue
        fi
        if [[ -n "$backup" ]] && ! mv -- "$backup" "$target"; then
            report_error "Could not restore $backup"
            failed=1
            continue
        fi
        if ! touch "$entry/restored"; then
            report_error "Restored $target but could not mark the record complete."
            failed=1
        fi
    done
    [[ "$found" == 1 ]] || return 1
    return "$failed"
}
