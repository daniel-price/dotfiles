#!/usr/bin/env bash
# Sourced helper: caller owns shell options. Only wrap noninteractive, nonsecret commands.
# Also support callers that source this library directly.
if ! declare -F status_line >/dev/null; then
    # shellcheck source=src/lib/common.sh
    source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
fi

logging_init() {
    local state_dir log_dir scope=${DOTFILES_LOG_SCOPE:-bootstrap}
    case "$scope" in
    bootstrap | profiles) ;;
    *) return 1 ;;
    esac
    state_dir=${XDG_STATE_HOME:-${HOME:?}/.local/state}
    log_dir="$state_dir/dotfiles/logs"
    (
        umask 077
        mkdir -p -- "$log_dir"
    ) || return 1
    [[ -d "$log_dir" && ! -L "$log_dir" && -O "$log_dir" ]] || return 1
    chmod 700 "$log_dir" || return 1
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        [[ "$DOTFILES_LOG_FILE" == "$log_dir"/"$scope"-* && -f "$DOTFILES_LOG_FILE" &&
            ! -L "$DOTFILES_LOG_FILE" && -O "$DOTFILES_LOG_FILE" && -w "$DOTFILES_LOG_FILE" ]] || return 1
        chmod 600 "$DOTFILES_LOG_FILE"
        return $?
    fi
    DOTFILES_LOG_FILE=$(
        umask 077
        mktemp "$log_dir/$scope-$(date +%Y%m%d-%H%M%S)-XXXXXX"
    ) || return 1
    export DOTFILES_LOG_FILE
}

# Warnings are recorded and shown as nonfatal failures, not raw log lines.
info() { log "$@"; }
warn() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        printf '[warn] %s\n' "$*" >>"$DOTFILES_LOG_FILE" || :
        status_line 33 2 "✗ $* (continuing)"
    else
        printf '[warn] %s\n' "$*" >&2
    fi
}
error() { report_error "$@"; }

# Called by the bootstrap entry point and its pre-update coordinator. A
# successful exec handoff replaces the coordinator without running its EXIT trap.
bootstrap_on_exit() {
    local status=$1
    if ((status != 0)); then
        printf '\n' >&2
        status_line '1;31' 2 "✗ Bootstrap failed (exit $status)."
        if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
            printf '  Log: %s\n' "$DOTFILES_LOG_FILE" >&2
        fi
    fi
}

# Animate in Bash before Gum is installed or if its renderer fails.
logging_fallback_spin() {
    local description=$1 worker=$2 index=0
    local -a frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    [[ -t 1 && -t 2 && "${TERM:-dumb}" != dumb ]] || return 0
    while kill -0 "$worker" 2>/dev/null; do
        printf '\r\033[2K%s %s' "${frames[index]}" "$description"
        index=$(((index + 1) % ${#frames[@]}))
        sleep 0.1
    done
    printf '\r\033[2K'
}

# Start the actual operation exactly once. The renderer observes its lifetime
# independently of the worker status. Scope job control and traps to this
# subshell; a cancellation stops the worker's process group, not the caller.
logging_spin() (
    local description=$1 worker status=0 gum_status=0
    shift
    set -m
    "$@" </dev/null >>"$DOTFILES_LOG_FILE" 2>&1 &
    worker=$!
    set +m
    cancel_step() {
        kill -TERM -- "-$worker" 2>/dev/null || kill -TERM "$worker" 2>/dev/null || :
        wait "$worker" 2>/dev/null || :
        if [[ -t 1 ]]; then
            printf '\r\033[2K'
        fi
        exit "$1"
    }
    trap 'cancel_step 130' INT
    trap 'cancel_step 143' TERM
    if [[ -x "${DOTFILES_GUM:-}" ]]; then
        # shellcheck disable=SC2016
        if "$DOTFILES_GUM" spin --title "$description" --spinner minidot --padding '0 0' -- bash -c '
            while kill -0 "$1" 2>/dev/null; do
                sleep 0.1
            done
        ' dotfiles-spin "$worker"; then
            :
        else
            gum_status=$?
            if ((gum_status == 130 || gum_status == 143)); then
                cancel_step "$gum_status"
            fi
            printf '[warn] Gum spinner failed (exit %s); using Bash spinner.\n' "$gum_status" >>"$DOTFILES_LOG_FILE" || :
            logging_fallback_spin "$description" "$worker"
        fi
    else
        logging_fallback_spin "$description" "$worker"
    fi
    wait "$worker" 2>/dev/null || status=$?
    if [[ -t 1 && -t 2 && "${TERM:-dumb}" != dumb ]]; then
        printf '\r\033[2K'
    fi
    return "$status"
)

# Show only the failed step's output, not earlier successful steps or private
# operations. Bound both bytes and lines and strip terminal control sequences.
logging_failure_tail() {
    local offset=$1 end=$2 output
    output=$(
        head -c "$end" "$DOTFILES_LOG_FILE" |
            tail -c "+$((offset + 1))" |
            tail -c 16384 |
            LC_ALL=C sed -E 
# Never wrap a command that needs the terminal for input (sudo/chsh/prompts).
run_step() {
    local private=false terminal_input=false description status=0 line_end=
    local -a pipeline_status
    case "${1:-}" in
    --sensitive)
        private=true
        shift
        ;;
    --terminal-input)
        # Only for reviewed commands whose authentication uses /dev/tty,
        # such as sudo. Never run a spinner over an authentication prompt.
        terminal_input=true
        shift
        ;;
    esac
    description=${1:-}
    [[ -n "$description" && $# -ge 2 ]] || {
        printf '✗ run_step requires a description and command.\n' >&2
        return 2
    }
    shift
    logging_init || {
        printf '✗ Cannot initialise the private dotfiles log.\n' >&2
        return 2
    }
    if [[ "$private" == true ]]; then
        "$@" </dev/null >/dev/null 2>&1 || status=$?
    else
        printf '\n=== %s: %s ===\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$description" >>"$DOTFILES_LOG_FILE" || return 2
        output_offset=$(wc -c <"$DOTFILES_LOG_FILE") || return 2
        if [[ "$terminal_input" == true ]]; then
            if [[ -t 1 && "${DOTFILES_VERBOSE:-false}" != true ]]; then
                printf '… %s\n' "$description"
            fi
            if [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
                if "$@" 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                    pipeline_status=("${PIPESTATUS[@]}")
                else
                    pipeline_status=("${PIPESTATUS[@]}")
                fi
                status=${pipeline_status[0]}
            else
                "$@" >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
            fi
        elif [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
            printf '%s\n' "$description"
            if "$@" </dev/null 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                pipeline_status=("${PIPESTATUS[@]}")
            else
                pipeline_status=("${PIPESTATUS[@]}")
            fi
            status=${pipeline_status[0]}
            if ((status == 0 && pipeline_status[1] != 0)); then
                status=${pipeline_status[1]}
            fi
        elif [[ -t 1 && -t 2 && "${TERM:-dumb}" != dumb ]]; then
            logging_spin "$description" "$@" || status=$?
        else
            "$@" </dev/null >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
        fi
        output_end=$(wc -c <"$DOTFILES_LOG_FILE") || output_end=$output_offset
        printf '[exit %s]\n' "$status" >>"$DOTFILES_LOG_FILE" || warn 'Could not finish writing the step log.'
    fi
    # Explicit CRLF also works when terminal ONLCR is disabled.
    if [[ -t 1 && -t 2 ]]; then
        line_end=$'\r\n'
    fi
    if ((status == 0)); then
        status_line 32 1 "✓ $description" "$line_end"
    else
        if [[ "$private" == true || "${DOTFILES_BOOTSTRAP_SUMMARY:-false}" == true ]]; then
            status_line 31 2 "✗ $description failed (exit $status)." "$line_end"
        else
            status_line 31 2 "✗ $description failed (exit $status). Log: $DOTFILES_LOG_FILE" "$line_end"
        fi
        if [[ "$private" != true && "${DOTFILES_VERBOSE:-false}" != true ]]; then
            logging_failure_tail "$output_offset" "$output_end"
        fi
    fi
    return "$status"
}

# Standalone helpers retain their original output unless called by bootstrap.
run_provision_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_step "$@"
    else
        shift
        "$@"
    fi
}

# Previews remain available for review in the private log; standalone
# invocations and verbose bootstrap display the original plan.
preview_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_concise "$@"
    else
        "$@"
    fi
}
s|\033\\[[0-?]*[ -/]*[@-~]||g' |
            LC_ALL=C tr -d '\000-\010\013-\037\177' |
            tail -n 25
    ) || return 0
    if [[ -n "$output" ]]; then
        printf '  Error output (last 25 lines):\n%s\n' "$output" >&2
    fi
}

# Private steps do not log or echo subprocess output, even in verbose mode.
# Never wrap a command that needs the terminal for input (sudo/chsh/prompts).
run_step() {
    local private=false terminal_input=false description status=0 line_end=$'\n'
    local -a pipeline_status
    case "${1:-}" in
    --sensitive)
        private=true
        shift
        ;;
    --terminal-input)
        # Only for reviewed commands whose authentication uses /dev/tty,
        # such as sudo. Never run a spinner over an authentication prompt.
        terminal_input=true
        shift
        ;;
    esac
    description=${1:-}
    [[ -n "$description" && $# -ge 2 ]] || {
        printf '✗ run_step requires a description and command.\n' >&2
        return 2
    }
    shift
    logging_init || {
        printf '✗ Cannot initialise the private dotfiles log.\n' >&2
        return 2
    }
    if [[ "$private" == true ]]; then
        "$@" </dev/null >/dev/null 2>&1 || status=$?
    else
        printf '\n=== %s: %s ===\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$description" >>"$DOTFILES_LOG_FILE" || return 2
        if [[ "$terminal_input" == true ]]; then
            if [[ -t 1 && "${DOTFILES_VERBOSE:-false}" != true ]]; then
                printf '… %s\n' "$description"
            fi
            if [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
                if "$@" 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                    pipeline_status=("${PIPESTATUS[@]}")
                else
                    pipeline_status=("${PIPESTATUS[@]}")
                fi
                status=${pipeline_status[0]}
            else
                "$@" >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
            fi
        elif [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
            printf '%s\n' "$description"
            if "$@" </dev/null 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                pipeline_status=("${PIPESTATUS[@]}")
            else
                pipeline_status=("${PIPESTATUS[@]}")
            fi
            status=${pipeline_status[0]}
            if ((status == 0 && pipeline_status[1] != 0)); then
                status=${pipeline_status[1]}
            fi
        elif [[ -t 1 && -t 2 && "${TERM:-dumb}" != dumb ]]; then
            logging_spin "$description" "$@" || status=$?
        else
            "$@" </dev/null >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
        fi
        printf '[exit %s]\n' "$status" >>"$DOTFILES_LOG_FILE" || warn 'Could not finish writing the step log.'
    fi
    # Explicit CRLF also works when terminal ONLCR is disabled.
    if [[ -t 1 && -t 2 ]]; then
        line_end=$'\r\n'
    fi
    if ((status == 0)); then
        status_line 32 1 "✓ $description" "$line_end"
    else
        if [[ "$private" == true || "${DOTFILES_BOOTSTRAP_SUMMARY:-false}" == true ]]; then
            status_line 31 2 "✗ $description failed (exit $status)." "$line_end"
        else
            status_line 31 2 "✗ $description failed (exit $status). Log: $DOTFILES_LOG_FILE" "$line_end"
        fi
    fi
    return "$status"
}

# Standalone helpers retain their original output unless called by bootstrap.
run_provision_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_step "$@"
    else
        shift
        "$@"
    fi
}

# Previews remain available for review in the private log; standalone
# invocations and verbose bootstrap display the original plan.
preview_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_concise "$@"
    else
        "$@"
    fi
}
\n' output_offset=0 output_end=0
    local -a pipeline_status
    case "${1:-}" in
    --sensitive)
        private=true
        shift
        ;;
    --terminal-input)
        # Only for reviewed commands whose authentication uses /dev/tty,
        # such as sudo. Never run a spinner over an authentication prompt.
        terminal_input=true
        shift
        ;;
    esac
    description=${1:-}
    [[ -n "$description" && $# -ge 2 ]] || {
        printf '✗ run_step requires a description and command.\n' >&2
        return 2
    }
    shift
    logging_init || {
        printf '✗ Cannot initialise the private dotfiles log.\n' >&2
        return 2
    }
    if [[ "$private" == true ]]; then
        "$@" </dev/null >/dev/null 2>&1 || status=$?
    else
        printf '\n=== %s: %s ===\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$description" >>"$DOTFILES_LOG_FILE" || return 2
        if [[ "$terminal_input" == true ]]; then
            if [[ -t 1 && "${DOTFILES_VERBOSE:-false}" != true ]]; then
                printf '… %s\n' "$description"
            fi
            if [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
                if "$@" 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                    pipeline_status=("${PIPESTATUS[@]}")
                else
                    pipeline_status=("${PIPESTATUS[@]}")
                fi
                status=${pipeline_status[0]}
            else
                "$@" >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
            fi
        elif [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
            printf '%s\n' "$description"
            if "$@" </dev/null 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                pipeline_status=("${PIPESTATUS[@]}")
            else
                pipeline_status=("${PIPESTATUS[@]}")
            fi
            status=${pipeline_status[0]}
            if ((status == 0 && pipeline_status[1] != 0)); then
                status=${pipeline_status[1]}
            fi
        elif [[ -t 1 && -t 2 && "${TERM:-dumb}" != dumb ]]; then
            logging_spin "$description" "$@" || status=$?
        else
            "$@" </dev/null >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
        fi
        printf '[exit %s]\n' "$status" >>"$DOTFILES_LOG_FILE" || warn 'Could not finish writing the step log.'
    fi
    # Explicit CRLF also works when terminal ONLCR is disabled.
    if [[ -t 1 && -t 2 ]]; then
        line_end=$'\r\n'
    fi
    if ((status == 0)); then
        status_line 32 1 "✓ $description" "$line_end"
    else
        if [[ "$private" == true || "${DOTFILES_BOOTSTRAP_SUMMARY:-false}" == true ]]; then
            status_line 31 2 "✗ $description failed (exit $status)." "$line_end"
        else
            status_line 31 2 "✗ $description failed (exit $status). Log: $DOTFILES_LOG_FILE" "$line_end"
        fi
    fi
    return "$status"
}

# Standalone helpers retain their original output unless called by bootstrap.
run_provision_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_step "$@"
    else
        shift
        "$@"
    fi
}

# Previews remain available for review in the private log; standalone
# invocations and verbose bootstrap display the original plan.
preview_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_concise "$@"
    else
        "$@"
    fi
}
s|\033\\[[0-?]*[ -/]*[@-~]||g' |
            LC_ALL=C tr -d '\000-\010\013-\037\177' |
            sed '$d' |
            tail -n 25
    ) || return 0
    if [[ -n "$output" ]]; then
        printf '  Error output (last 25 lines):\n%s\n' "$output" >&2
    fi
}

# Private steps do not log or echo subprocess output, even in verbose mode.
# Never wrap a command that needs the terminal for input (sudo/chsh/prompts).
run_step() {
    local private=false terminal_input=false description status=0 line_end=$'\n'
    local -a pipeline_status
    case "${1:-}" in
    --sensitive)
        private=true
        shift
        ;;
    --terminal-input)
        # Only for reviewed commands whose authentication uses /dev/tty,
        # such as sudo. Never run a spinner over an authentication prompt.
        terminal_input=true
        shift
        ;;
    esac
    description=${1:-}
    [[ -n "$description" && $# -ge 2 ]] || {
        printf '✗ run_step requires a description and command.\n' >&2
        return 2
    }
    shift
    logging_init || {
        printf '✗ Cannot initialise the private dotfiles log.\n' >&2
        return 2
    }
    if [[ "$private" == true ]]; then
        "$@" </dev/null >/dev/null 2>&1 || status=$?
    else
        printf '\n=== %s: %s ===\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$description" >>"$DOTFILES_LOG_FILE" || return 2
        if [[ "$terminal_input" == true ]]; then
            if [[ -t 1 && "${DOTFILES_VERBOSE:-false}" != true ]]; then
                printf '… %s\n' "$description"
            fi
            if [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
                if "$@" 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                    pipeline_status=("${PIPESTATUS[@]}")
                else
                    pipeline_status=("${PIPESTATUS[@]}")
                fi
                status=${pipeline_status[0]}
            else
                "$@" >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
            fi
        elif [[ "${DOTFILES_VERBOSE:-false}" == true ]]; then
            printf '%s\n' "$description"
            if "$@" </dev/null 2>&1 | tee -a "$DOTFILES_LOG_FILE"; then
                pipeline_status=("${PIPESTATUS[@]}")
            else
                pipeline_status=("${PIPESTATUS[@]}")
            fi
            status=${pipeline_status[0]}
            if ((status == 0 && pipeline_status[1] != 0)); then
                status=${pipeline_status[1]}
            fi
        elif [[ -t 1 && -t 2 && "${TERM:-dumb}" != dumb ]]; then
            logging_spin "$description" "$@" || status=$?
        else
            "$@" </dev/null >>"$DOTFILES_LOG_FILE" 2>&1 || status=$?
        fi
        printf '[exit %s]\n' "$status" >>"$DOTFILES_LOG_FILE" || warn 'Could not finish writing the step log.'
    fi
    # Explicit CRLF also works when terminal ONLCR is disabled.
    if [[ -t 1 && -t 2 ]]; then
        line_end=$'\r\n'
    fi
    if ((status == 0)); then
        status_line 32 1 "✓ $description" "$line_end"
    else
        if [[ "$private" == true || "${DOTFILES_BOOTSTRAP_SUMMARY:-false}" == true ]]; then
            status_line 31 2 "✗ $description failed (exit $status)." "$line_end"
        else
            status_line 31 2 "✗ $description failed (exit $status). Log: $DOTFILES_LOG_FILE" "$line_end"
        fi
    fi
    return "$status"
}

# Standalone helpers retain their original output unless called by bootstrap.
run_provision_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_step "$@"
    else
        shift
        "$@"
    fi
}

# Previews remain available for review in the private log; standalone
# invocations and verbose bootstrap display the original plan.
preview_step() {
    if [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        run_concise "$@"
    else
        "$@"
    fi
}
