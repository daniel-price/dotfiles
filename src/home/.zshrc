# Powerlevel10k instant prompt must load before other interactive setup.
# Keep VS Code's terminal behaviour as in the previous .cfg configuration.
if [[ -o interactive && "${TERM_PROGRAM:-}" != vscode &&
      -r "$HOME/.local/share/dotfiles/powerlevel10k/powerlevel10k.zsh-theme" ]]; then
  _dotfiles_p10k_cache="${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${USER}.zsh"
  if [[ -r "$_dotfiles_p10k_cache" ]]; then
    source "$_dotfiles_p10k_cache"
  fi
  unset _dotfiles_p10k_cache
fi

# doc: option interactivecomments | Allows pasted commands containing # comments in interactive sessions; noninteractive sessions are unaffected.
# Allow pasted commands with # comments in interactive Zsh sessions.
if [[ -o interactive ]]; then
  setopt interactivecomments
fi

# The verified mise installer uses ~/.local/bin rather than a system directory.
# Add it once so the pinned mise binary is available in future zsh sessions.
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  export PATH="$HOME/.local/bin:$PATH"
fi

# Add personal scripts to PATH so they can be run from anywhere.
_dotfiles_bin="${${(%):-%x}:A:h:h}/bin"
if [[ -d "$_dotfiles_bin" && ":$PATH:" != *":$_dotfiles_bin:"* ]]; then
  export PATH="$_dotfiles_bin:$PATH"
fi
unset _dotfiles_bin

# Activate mise with native global config and selected machine modules.
_dotfiles_zsh_dir=${${(%):-%x}:A:h}/.config/zsh
if (( $+commands[mise] )); then
  eval "$(mise activate zsh)"
elif [[ -x "$HOME/.local/bin/mise" ]]; then
  eval "$("$HOME/.local/bin/mise" activate zsh)"
fi

# doc: option sharehistory | Persist and share command history across interactive shells and panes.
if [[ -o interactive ]]; then
  # Preserve the history file and retention used by the previous configuration.
  HISTFILE="$HOME/.zsh_history"
  HISTSIZE=10000000
  SAVEHIST=10000000
  setopt sharehistory histignorespace
  unsetopt incappendhistory incappendhistorytime histreduceblanks
fi

# Zoxide must initialize before its bookmark wrapper.
if (( $+commands[zoxide] )); then
  eval "$(zoxide init zsh)"
  [[ -r "$_dotfiles_zsh_dir/zoxide-bookmarks.zsh" ]] &&
    source "$_dotfiles_zsh_dir/zoxide-bookmarks.zsh"
fi

if [[ -o interactive ]]; then
  if [[ -d "$_dotfiles_zsh_dir/functions" ]]; then
    fpath=("$_dotfiles_zsh_dir/functions" $fpath)
    for _dotfiles_function in "$_dotfiles_zsh_dir/functions"/*(N-.); do
      autoload -Uz "${_dotfiles_function:t}"
    done
    unset _dotfiles_function
  fi
  autoload -Uz compinit
  compinit
  [[ -r "$_dotfiles_zsh_dir/completions.zsh" ]] &&
    source "$_dotfiles_zsh_dir/completions.zsh"
fi

[[ -r "$_dotfiles_zsh_dir/aliases.zsh" ]] &&
  source "$_dotfiles_zsh_dir/aliases.zsh"

# doc: prompt theme | Powerlevel10k is loaded for interactive Zsh outside VS Code when installed; otherwise the default prompt remains.
# doc: prompt font | Use a Nerd Font in your terminal to display prompt glyphs correctly.
# Use the exact reviewed Powerlevel10k prompt configuration from .cfg.
# The theme is an optional, commit-pinned mise bootstrap repository; startup
# must remain healthy when it hasn't been installed or is unavailable.
if [[ -o interactive && "${TERM_PROGRAM:-}" != vscode ]]; then
  _dotfiles_p10k_theme="$HOME/.local/share/dotfiles/powerlevel10k/powerlevel10k.zsh-theme"
  if [[ -r "$_dotfiles_p10k_theme" && -r "$_dotfiles_zsh_dir/p10k.zsh" ]]; then
    POWERLEVEL9K_DISABLE_CONFIGURATION_WIZARD=true
    source "$_dotfiles_p10k_theme"
    source "$_dotfiles_zsh_dir/p10k.zsh"
  fi
  unset _dotfiles_p10k_theme
fi
# Shared search exclusions, independent of Git tracking.
_dotfiles_search_dir="$HOME/.config/dotfiles"
if [[ -r "$_dotfiles_search_dir/search.ignore" ]]; then
  rg() {
    command rg --ignore-file "$HOME/.config/dotfiles/search.ignore" "$@"
  }
  fd() {
    command fd --ignore-file "$HOME/.config/dotfiles/search.ignore" "$@"
  }
  if (( $+commands[fd] )); then
    export FZF_DEFAULT_COMMAND='fd --type f --hidden --ignore-file "$HOME/.config/dotfiles/search.ignore"'
    export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
    export FZF_ALT_C_COMMAND='fd --type d --hidden --ignore-file "$HOME/.config/dotfiles/search.ignore"'
  fi
fi
unset _dotfiles_search_dir
unset _dotfiles_zsh_dir

# doc: inline autosuggestions | Bookmark-first suggestions, then command history.
# Load only in interactive shells; startup must never install dependencies.
if [[ -o interactive ]]; then
  _dotfiles_autosuggestions="${${(%):-%x}:A:h}/.config/zsh/autosuggestions.zsh"
  if [[ -r "$_dotfiles_autosuggestions" ]]; then
    source "$_dotfiles_autosuggestions"
  fi
  unset _dotfiles_autosuggestions
fi

# doc: key Ctrl+R | Search local Atuin command history when installed; Up retains native Zsh history.
if [[ -o interactive ]] && (( $+commands[atuin] )); then
  eval "$(atuin init zsh --disable-up-arrow)"
fi

# Send the remote directory as a terminal title, without forwarding sockets or credentials.
if [[ -o interactive && -n ${SSH_CONNECTION:-} ]]; then
  _dotfiles_ssh_title() {
    [[ -t 1 ]] || return 0
    local label="ssh ${HOST%%.*}:${PWD:t}"
    printf '\033]2;%s\007' "${label//[[:cntrl:]]/}"
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook precmd _dotfiles_ssh_title
fi

# doc: Zellij tab names | Rename the active tab to the Git root or current directory on directory changes.
if [[ -o interactive && -n "${ZELLIJ:-}" ]] && (( $+commands[zellij] )); then
  _dotfiles_zellij_tab_name_update() {
    [[ "$ZSH_SUBSHELL" -eq 0 && -n "${ZELLIJ:-}" ]] || return 0
    local root tab_name
    root=$(command git rev-parse --show-toplevel 2>/dev/null) || root=$PWD
    tab_name=${root:t}
    [[ -n "$tab_name" ]] || return 0
    command zellij action rename-tab "$tab_name" >/dev/null 2>&1 || :
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook chpwd _dotfiles_zellij_tab_name_update
  _dotfiles_zellij_tab_name_update

  # Only observe our own pane. The pipe closes when ssh returns, even on failure.
  _dotfiles_watch_ssh_title() {
    local pane=${ZELLIJ_PANE_ID#terminal_} row tab original title last
    zmodload zsh/zselect || return
    while true; do
      row=$(command zellij action list-panes --json | command jq -er --arg id "$pane" '
        .[] | select(.is_plugin == false and (.id | tostring) == $id)
        | [.tab_id, .tab_name, .title] | map(tostring | gsub("[[:cntrl:]]"; "")) | join("\t")') || break
      if [[ -z $tab ]]; then
        tab=${row%%$'\t'*}
        original=${row#*$'\t'}
        original=${original%%$'\t'*}
      fi
      [[ ${row%%$'\t'*} == "$tab" ]] || break
      title=${row##*$'\t'}
      if [[ $title == 'ssh '*:* && $title != "$last" ]]; then
        command zellij action rename-tab-by-id "$tab" "${title[1,100]}" || break
        last=$title
      fi
      # A timeout means SSH is still running. EOF means the writer has closed.
      zselect -t 100 0 && break
    done
    if [[ -n $last ]]; then
      command zellij action rename-tab-by-id "$tab" "$original"
    fi
  }

  ssh() {
    if [[ -z ${ZELLIJ_PANE_ID:-} || ! -t 0 || ! -t 1 ]] || (( ! $+commands[jq] )); then
      command ssh "$@"
      return $?
    fi
    local notify_fd
    printf '\033[22;0t'
    exec {notify_fd}> >(_dotfiles_watch_ssh_title >/dev/null 2>&1)
    {
      command ssh "$@"
    } always {
      printf '\033[23;0t'
      exec {notify_fd}>&-
    }
  }
fi

# Load syntax highlighting last, after interactive widgets have been registered.
if [[ -o interactive && -r "$HOME/.local/share/dotfiles/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ]]; then
  source "$HOME/.local/share/dotfiles/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
fi
