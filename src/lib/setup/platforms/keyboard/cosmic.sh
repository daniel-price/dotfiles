#!/usr/bin/env bash
# COSMIC stores XKB options in one RON field. Record only the line we own.
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

# shellcheck source=src/lib/common.sh
source "$ROOT/src/lib/common.sh"

main() {
    local mode=apply write=false config state_dir state line original='' replacement='' found=0
    local before updated='' prefix options suffix temp record saved applied
    case "$*" in
    '') ;;
    --apply) write=true ;;
    --restore) mode=restore ;;
    '--restore --apply')
        mode=restore
        write=true
        ;;
    *) die 'Usage: cosmic.sh [--apply | --restore [--apply]]' ;;
    esac

    config="$HOME/.config/cosmic/com.system76.CosmicComp/v1/xkb_config"
    state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/keyboard"
    state="$state_dir/cosmic-options"
    if [[ ! -f "$config" || -L "$config" ]]; then
        log 'COSMIC keyboard config not found as a regular file; no changes made.'
        [[ "$mode" != restore ]]
        return
    fi
    before=$(cat "$config") || die 'Cannot read COSMIC keyboard config.'
    # Match exactly one options field, not layout/variant or commented text.
    while IFS= read -r line; do
        if [[ "$line" =~ ^([[:space:]]*options:[[:space:]]*)Some\(\"([^\"]*)\"\)([[:space:]]*,?[[:space:]]*)$ ]]; then
            prefix=${BASH_REMATCH[1]}
            options=${BASH_REMATCH[2]}
            suffix=${BASH_REMATCH[3]}
            found=$((found + 1))
            original=$line
            case ",$options," in
            *,ctrl:nocaps,*) replacement=$line ;;
            *)
                if [[ ",$options," =~ ,(caps:|ctrl:)[^,]*, ]]; then
                    log 'COSMIC already has a Caps/Ctrl XKB option; leaving it unchanged.'
                    [[ "$mode" != restore ]]
                    return
                fi
                replacement="${prefix}Some(\"${options:+$options,}ctrl:nocaps\")$suffix"
                ;;
            esac
        elif [[ "$line" =~ ^([[:space:]]*options:[[:space:]]*)None([[:space:]]*,?[[:space:]]*)$ ]]; then
            found=$((found + 1))
            original=$line
            replacement="${BASH_REMATCH[1]}Some(\"ctrl:nocaps\")${BASH_REMATCH[2]}"
        fi
    done <<<"$before"
    [[ "$found" == 1 ]] || die 'COSMIC keyboard options format was unexpected; no changes made.'

    if [[ -e "$state" || -L "$state" ]]; then
        [[ -d "$state_dir" && ! -L "$state_dir" && -f "$state" && ! -L "$state" && -O "$state" ]] ||
            die 'Unsafe COSMIC keyboard recovery record.'
        {
            IFS= read -r saved && IFS= read -r applied && ! IFS= read -r line
        } <"$state" || die 'Invalid COSMIC keyboard recovery record.'
        if [[ "$mode" == restore ]]; then
            if [[ "$original" == "$saved" ]]; then
                replacement=$original
            elif [[ "$original" == "$applied" ]]; then
                replacement=$saved
            else
                die 'COSMIC options changed since apply; refusing to overwrite them.'
            fi
        elif [[ "$original" == "$applied" ]]; then
            log 'COSMIC Caps Lock is already mapped to Ctrl.'
            return 0
        elif [[ "$original" != "$saved" || "$replacement" != "$applied" ]]; then
            die 'COSMIC options conflict with an existing recovery record.'
        fi
    elif [[ "$mode" == restore ]]; then
        log 'No COSMIC keyboard recovery record; existing mappings are left unchanged.'
        return 0
    elif [[ "$original" == "$replacement" ]]; then
        log 'COSMIC Caps Lock is already mapped to Ctrl; no recovery record created.'
        return 0
    fi

    if [[ "$write" == false || "$mode" == restore ]]; then
        printf 'COSMIC options: %s -> %s\n' "$original" "$replacement"
    fi
    [[ "$write" == true ]] || return 0
    if [[ "$mode" == restore ]]; then
        confirm 'Restore original COSMIC keyboard options?' || return 0
    else
        confirm 'Set Caps Lock to act as an additional Ctrl key in COSMIC keyboard settings?' || return 0
    fi
    [[ -f "$config" && ! -L "$config" && "$(cat "$config")" == "$before" ]] ||
        die 'COSMIC keyboard config changed during approval.'
    if [[ "$mode" == apply && ! -e "$state" ]]; then
        (
            umask 077
            mkdir -p "$state_dir" &&
                [[ ! -L "$state_dir" && -O "$state_dir" ]] &&
                record=$(mktemp "$state_dir/.options.XXXXXX") &&
                printf '%s\n%s\n' "$original" "$replacement" >"$record" &&
                ln "$record" "$state" &&
                rm "$record"
        ) || die 'Could not save original COSMIC keyboard options; no config changes made.'
    fi

    if [[ "$original" != "$replacement" ]]; then
        # Preserve other fields, including edits made between apply and restore.
        while IFS= read -r line; do
            [[ "$line" != "$original" ]] || line=$replacement
            updated+="$line"$'\n'
        done <<<"$before"
        temp=$(mktemp "$config.XXXXXX") || die 'Cannot prepare COSMIC keyboard config.'
        trap 'rm -f -- "$temp"' EXIT
        printf '%s' "$updated" >"$temp"
        chmod --reference="$config" "$temp"
        [[ -f "$config" && ! -L "$config" && "$(cat "$config")" == "$before" ]] ||
            die 'COSMIC keyboard config changed; no changes made.'
        mv -- "$temp" "$config" || die 'Cannot write COSMIC keyboard config.'
        trap - EXIT
    fi
    if [[ "$mode" == restore ]]; then
        rm -- "$state" || die 'Restored options but could not remove the recovery record.'
        log 'Restored original COSMIC keyboard options.'
    else
        if [[ -n "${DOTFILES_LOG_FILE:-}" && "${DOTFILES_VERBOSE:-false}" != true ]]; then
            printf '✓ Mapped Caps Lock to Ctrl\n'
        fi
        log 'Saved COSMIC mapping. Log out and back in if the change is not immediate.'
    fi
}

main "$@"
