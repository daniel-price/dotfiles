# Global search exclusions

Base interactive Zsh applies the shared search.ignore file to rg, fd and fzf's default file/directory sources. Git tracking is unchanged. Use `command rg` or `command fd` to bypass the shell wrappers, or `--no-ignore` (and `--hidden` when needed). Fzf filters piped input as supplied; it cannot exclude paths from arbitrary input. Non-Zsh callers can pass the shared ignore file explicitly.
