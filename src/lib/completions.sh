# shellcheck shell=bash
# Sourced by Bash or Zsh. Only inspect Base scripts, never arbitrary PATH entries.
_dotfiles_register_completions() {
    command -v argc >/dev/null 2>&1 || return 0
    local dir=$1 shell=$2 file name
    local -a names=()
    while IFS= read -r file; do
        name=${file##*/}
        [[ -x "$file" && -f "$file" && "$name" != *[!a-z0-9,-]* ]] || continue
        names+=("$name")
    done < <(command grep -lE '^# @(describe|cmd|flag|option|arg)( |$)' "$dir"/,* /dev/null)
    if ((${#names[@]})); then
        # Bash before 4.4 lacks the nosort completion option used by argc.
        if [[ $shell == bash ]] && ((BASH_VERSINFO[0] * 10 + BASH_VERSINFO[1] < 44)); then
            # shellcheck disable=SC1090
            source <(argc --argc-completions bash "${names[@]}" | sed 's/ -o nosort / /')
        else
            # shellcheck disable=SC1090
            source <(argc --argc-completions "$shell" "${names[@]}")
        fi
    fi
}

if [[ -n ${ZSH_VERSION:-} ]]; then
    _dotfiles_register_completions "$1" zsh
else
    _dotfiles_register_completions "${BASH_SOURCE[0]%/*}/../bin" bash
fi
unset -f _dotfiles_register_completions
