# Portable completions for comma commands; sourced after compinit.
_dotfiles_repeat() {
  _arguments '1:positive count:' '*::command and arguments:_normal'
}
_dotfiles_until_failure() {
  _arguments '*::command and arguments:_normal'
}
_dotfiles_wt() {
  _arguments '1:new branch name:'
}
_dotfiles_opencode() {
  _arguments \
    '(-c --continue -s --session)'{-c,--continue}'[resume the last session]' \
    '(-c --continue -s --session)'{-s,--session}'[resume a specific session]:session ID:' \
    '--profile-dir[use a profile]:profile directory:_directories' \
    '--project[select a checkout]:project directory:_directories' \
    '*--credential-env[pass a credential by name]:variable:(ANTHROPIC_API_KEY OPENAI_API_KEY OPENROUTER_API_KEY)' \
    '--dry-run[preview the launch]' \
    '(- *)'{-h,--help}'[show help]'
}
compdef _dotfiles_opencode ,opencode
compdef _dotfiles_repeat ,repeat
compdef _dotfiles_until_failure ,until-failure
compdef _dotfiles_wt ,wt

_dotfiles_src=${${(%):-%x}:A:h:h:h:h}
source "$_dotfiles_src/lib/completions.sh" "$_dotfiles_src/bin"
unset _dotfiles_src

# Offer exact bookmark names while retaining Zoxide's native completion.
_dotfiles_z() {
  if (( CURRENT == 2 && ${+functions[__zoxide_z_complete]} )); then
    local -a bookmarks
    bookmarks=("${(@k)DOTFILES_Z_BOOKMARKS}")
    compadd -Q -a bookmarks
  fi
  __zoxide_z_complete "$@"
}
if (( ${+functions[__zoxide_z_complete]} )); then
  compdef _dotfiles_z z
fi
