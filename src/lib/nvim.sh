#!/usr/bin/env bash
# Shared LazyVim checkout and plugin verification operations. No side effects on source.

NVIM_CONFIG_REMOTE='https://github.com/daniel-price/lazyvim.git'

nvim_require_clean() {
    local changes
    changes=$(git -C "$1" status --porcelain --untracked-files=all) || {
        report_error "Could not check Neovim Git status in $1."
        return 1
    }
    if [[ -n "$changes" ]]; then
        report_error "Neovim config has uncommitted changes. Commit or stash them in $1 before retrying."
        printf '%s\n' "$changes" >&2
        return 1
    fi
}

# Return 2 only for a clean checkout with a different origin.
nvim_validate_checkout() {
    local config=$1 origin

    if [[ -L "$config" || ! -d "$config" ]] ||
        [[ "$(git -C "$config" rev-parse --show-toplevel 2>/dev/null || :)" != "$(cd "$config" && pwd -P)" ]]; then
        log "Neovim config is not the expected Git checkout: $config"
        return 1
    fi

    origin=$(git -C "$config" remote get-url origin 2>/dev/null) || {
        log 'Neovim config has no origin remote.'
        return 1
    }
    nvim_require_clean "$config" || return 1
    case "${origin%.git}" in
    "${NVIM_CONFIG_REMOTE%.git}" | git@github.com:daniel-price/lazyvim | ssh://git@github.com/daniel-price/lazyvim) ;;
    *)
        status_warning "Unexpected LazyVim origin in $config"
        case "$origin" in
        git@github.com:* | https://github.com/* | ssh://git@github.com/*)
            printf '  Current:  %q\n' "${origin%%[?#]*}" >&2
            ;;
        *) printf '  Current:  (hidden, inspect with git remote get-url origin)\n' >&2 ;;
        esac
        printf '  Expected: %s\n' "$NVIM_CONFIG_REMOTE" >&2
        return 2
        ;;
    esac

    [[ "$(git -C "$config" symbolic-ref --quiet --short HEAD 2>/dev/null || :)" == main ]] ||
        {
            log 'Neovim config must be on main.'
            return 1
        }
    [[ -f "$config/lazy-lock.json" ]] ||
        {
            log 'Neovim lazy-lock.json is missing.'
            return 1
        }
}

nvim_clone_checkout() {
    run_step "Cloning Neovim configuration" git clone --branch main --single-branch "$NVIM_CONFIG_REMOTE" "$1" ||
        {
            report_error 'Could not clone the LazyVim configuration.'
            return 1
        }
    nvim_validate_checkout "$1" || return 1
}

# Stage and validate the clone beside the original before switching directories.
nvim_replace_checkout() (
    local config=$1 backup
    backup=$(mktemp -d "$config.backup-$(date +%Y%m%d-%H%M%S).XXXXXX") ||
        {
            report_error 'Could not create Neovim backup directory.'
            return 1
        }
    trap 'rm -rf -- "$backup/new"; rmdir "$backup" 2>/dev/null || :' EXIT
    nvim_clone_checkout "$backup/new" || return 1
    nvim_require_clean "$config" || return 1
    mv "$config" "$backup/nvim" ||
        {
            report_error 'Could not back up Neovim configuration.'
            return 1
        }
    if ! mv "$backup/new" "$config"; then
        report_error 'Could not install the new Neovim configuration.'
        mv "$backup/nvim" "$config" || report_error "Restore the original manually from $backup/nvim."
        return 1
    fi
    status_success "Previous Neovim configuration saved in $backup/nvim"
)

# Only bootstrap offers replacement. Return 2 when the user skips setup.
nvim_prepare_checkout() {
    local config=$1 result=0
    if [[ ! -e "$config" && ! -L "$config" ]]; then
        confirm "Clone the public LazyVim configuration into $config?" || return 2
        mkdir -p "$(dirname "$config")" || return 1
        nvim_clone_checkout "$config"
        return $?
    fi

    nvim_validate_checkout "$config" || result=$?
    [[ "$result" == 2 ]] || return "$result"
    confirm "Back up $config and clone the expected repository?" || return 2
    nvim_replace_checkout "$config"
}

# Caller validates the checkout first. Fetch failure is tolerable during
# bootstrap only; a divergent history is never safe to update.
nvim_sync_checkout() {
    local config=$1 allow_offline=${2:-}

    local -a fetch_step=(run_concise) merge_step=(run_concise)
    if declare -F run_provision_step >/dev/null 2>&1 && [[ -n "${DOTFILES_LOG_FILE:-}" ]]; then
        fetch_step=(run_provision_step 'Fetching Neovim configuration')
        merge_step=(run_provision_step 'Updating Neovim configuration')
    fi
    if ! "${fetch_step[@]}" git -C "$config" fetch origin main; then
        if [[ "$allow_offline" == --allow-offline ]]; then
            log 'Neovim fetch failed (possibly offline); using existing clean checkout.'
            return 0
        fi
        log 'Could not fetch the latest LazyVim main.'
        return 1
    fi

    "${merge_step[@]}" git -C "$config" merge --ff-only FETCH_HEAD || {
        log 'Neovim main has diverged from origin/main; resolve it manually.'
        return 1
    }
}

# Additional Neovim -c options (restore, clean, etc.) run before verification.
nvim_verify_plugins() {
    local mise=$1 verify
    shift

    verify='lua local ok,err=pcall(function() local cfg=require("lazy.core.config"); local lock=vim.json.decode(table.concat(vim.fn.readfile(vim.fn.stdpath("config").."/lazy-lock.json"),"\n")); for name,p in pairs(cfg.plugins) do if not (p._ and p._.is_local) then local want=lock[name]; assert(want and want.commit, "Plugin missing from lazy-lock.json: "..name); assert(vim.fn.isdirectory(p.dir)==1, "Plugin not installed: "..name); local got=vim.fn.systemlist({"git","-C",p.dir,"rev-parse","HEAD"})[1]; assert(vim.v.shell_error==0 and got==want.commit, "Plugin does not match lockfile: "..name) end end end); if not ok then vim.api.nvim_err_writeln(err); vim.cmd("cquit 1") end'
    "$mise" -C / exec -- nvim --headless "$@" -c "$verify" -c 'qa!'
}

# Run parser synchronization and validation in separate Neovim processes.
nvim_check_parsers() {
    local mise=$1 lib_dir=$2 mode=$3
    DOTFILES_NVIM_PARSER_SCRIPT="$lib_dir/nvim-parsers.lua" DOTFILES_NVIM_PARSER_MODE="$mode" \
        "$mise" -C / exec -- nvim --headless \
        -c 'lua local ok,err=xpcall(function() dofile(vim.env.DOTFILES_NVIM_PARSER_SCRIPT)[vim.env.DOTFILES_NVIM_PARSER_MODE]() end, debug.traceback); if not ok then vim.api.nvim_err_writeln(err); vim.cmd("cquit 1") end' \
        -c 'qa!'
}

# Surface Mason failures that would otherwise stay inside captured Neovim output.
nvim_report_mason_failure() {
    local file=$1 detail=''
    [[ -s "$file" ]] || return 0
    IFS= read -r detail <"$file" || :
    [[ -n "$detail" ]] || return 0
    report_error "Neovim Mason installations failed: $detail"
}

# Work with a private copy of the reviewed lockfile and a clean parser download
# cache. No startup or plugin operation may replace the canonical lockfile.
nvim_bootstrap_plugins() (
    local mise=$1 config=$2 lib_dir=$3 scratch failure_file status=0
    scratch=$(make_temp_dir_physical dotfiles-nvim) || return 1
    trap 'rm -rf -- "$scratch"' EXIT
    failure_file="$scratch/mason-failures"
    cp "$config/lazy-lock.json" "$scratch/original.json" || return 1
    cp "$scratch/original.json" "$scratch/lock.json" || return 1

    local -a nvim_command=(
        env DOTFILES_NVIM_CONFIG="$config"
        DOTFILES_NVIM_LOCK="$scratch/lock.json"
        DOTFILES_NVIM_ORIGINAL="$scratch/original.json"
        DOTFILES_NVIM_SUCCESS="$scratch/success"
        DOTFILES_NVIM_FAILURE_FILE="$failure_file"
        DOTFILES_NVIM_MASON_SCRIPT="$lib_dir/nvim-mason.lua"
        DOTFILES_NVIM_BOOTSTRAP_SCRIPT="$lib_dir/nvim-bootstrap.lua"
        XDG_CACHE_HOME="$scratch/cache"
        "$mise" -C / exec -- nvim --headless
        --cmd 'lua dofile(vim.env.DOTFILES_NVIM_BOOTSTRAP_SCRIPT)'
        -c 'lua DotfilesNvimFinish()' -c 'qa!'
    )
    if declare -F run_step >/dev/null 2>&1; then
        run_step 'Restoring Neovim plugins and language tools' "${nvim_command[@]}" || status=$?
    else
        log 'Restoring locked Neovim plugins and installing language tools (progress follows).'
        "${nvim_command[@]}" || status=$?
    fi

    if ! cmp -s "$scratch/original.json" "$config/lazy-lock.json"; then
        # The checkout was clean before this operation. Do not leave an
        # accidental lockfile rewrite behind, even when Neovim fails.
        cp "$scratch/original.json" "$config/lazy-lock.json" || return 1
        log 'Neovim unexpectedly modified its lockfile; restored the original.'
        return 1
    fi
    if ((status != 0)) || [[ ! -f "$scratch/success" ]]; then
        nvim_report_mason_failure "$failure_file"
        log 'Neovim setup failed or did not reach verification.'
        return 1
    fi
)
