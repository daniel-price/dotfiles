# Tool configuration

| Tool | Configuration |
| --- | --- |
| Git | `~/.config/git/config` |
| Atuin | `~/.config/atuin/config.toml` |
| StyLua | `~/.config/stylua.toml` |

Git uses Delta for formatted output without automatic paging. To page a long diff explicitly, run `git --no-pager diff | delta --paging=always`.

Atuin shell integration and sync are opt-in.

Zellij's managed `layouts/default.kdl` restores the compact tab-bar layout. Bootstrap previews existing layout conflicts before replacing them; standalone cleanup recognises the managed link.
