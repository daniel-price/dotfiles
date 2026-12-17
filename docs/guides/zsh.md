# Zsh aliases, navigation, prompt and autosuggestions

The [Zsh configuration](../../.config/zsh/zshrc) activates mise, loads reviewed aliases and configures zoxide. Optional software is selected through [mise machine modules](mise-modules.md), without a custom Zsh profile loader.

## Git aliases

- `git main` and `git master` save changes as a WIP commit, switch to the local default branch, hard-reset it to the fetched origin default and pull. Local-only commits on the default branch (including WIP saved there) leave the branch history. Use `git reflog` to recover them.
- `git rsom` soft-resets the current branch to the fetched origin default, preserving the index and working tree.
- `git rhom` hard-resets the current branch to the same target. **Unsaved tracked changes are lost.**

## Clipboard

```sh
,copy-from-path "path/to/file.txt"
,copy-from-path
,copy-from-path --last
```

Copies file contents (not the filename) using the same system clipboard as `,copy`. With no argument, scan the last 200 lines of the current Zellij pane, automatically copy a single readable path or select among multiple paths (newest first). `--last` skips the selector. Detection supports absolute paths, `~/` and relative paths containing `/`, including quoted or escaped spaces. Relative paths use the current directory; use an explicit file path outside Zellij or for ambiguous output. The former `,copyFile` and `,killPort` commands are now `,copy-from-path` and `,kill-port`. For streamed output, use `command | ,copy` or `command | tc` to also display it.

## Zoxide bookmarks

Use `z nvim-plugins` and `z mason-plugins` to jump to Neovim directories. Other `z` queries still use zoxide. Tab completion works independently of autosuggestions.

## Inline autosuggestions

The optional [zsh-autosuggestions](https://github.com/zsh-users/zsh-autosuggestions) plugin shows suggested commands in muted text. Typing `z n` suggests `z nvim-plugins` when the directory exists. If there is no matching bookmark, it suggests from command history. Press **Right Arrow** (or **End**) to accept and **Enter** to execute.

With the OpenCode module enabled, type `,opencode -` and press **Right Arrow** to accept `,opencode -c` (resume the last session). Press **Tab** to list flags even without the autosuggestions plugin.

Bootstrap offers a **commit-pinned Git checkout** at `~/.local/share/dotfiles/zsh-autosuggestions`. Preview or approve it separately:

```sh
bash ~/.dotfiles/setup/setup-autosuggestions.sh
bash ~/.dotfiles/setup/setup-autosuggestions.sh --apply
```

Every install requires approval. The shell starts normally without the plugin; startup never downloads anything. Existing/conflicting plugin directories are preserved. System packages (`apt install zsh-autosuggestions`, `brew install zsh-autosuggestions`) are also supported. Set `DOTFILES_ZSH_AUTOSUGGESTIONS_FILE` to load an explicit plugin file.

## Prompt

Powerlevel10k is a separate optional pinned checkout, offered by `setup/setup-prompt.sh`. It loads outside VS Code with the reviewed `p10k.zsh` configuration.

The prompt expects **MesloLGS NF**, Powerlevel10k's recommended Nerd Font. The reviewed Ghostty configuration (`~/.config/ghostty/config`) selects it. Bootstrap offers to install the four font faces alongside the optional Zsh prompt setup, regardless of terminal; headless machines can decline, and existing user font files are never overwritten.

Preview or install missing faces manually on macOS or Pop!_OS:

```sh
bash ~/.dotfiles/setup/setup-fonts.sh
bash ~/.dotfiles/setup/setup-fonts.sh --apply
```

Fonts are downloaded from an immutable `powerlevel10k-media` commit. Installation is user-local (`~/.local/share/fonts` on Linux, `~/Library/Fonts` on macOS), without elevated privileges. Restart Ghostty or reload its configuration after installation. On macOS, Ghostty's application-specific config may override the shared config. If another terminal renders the prompt, select `MesloLGS NF` in that terminal too.

## Ghostty application

The Ghostty application and configuration are both declared in the regular machine `setup/mise.toml`. Bootstrap previews the OS package changes and asks for **one explicit approval** to install missing Zsh/Ghostty packages.

- **Pop!_OS 24.04:** `apt:ghostty` uses the **unofficial** [mkasberg Ghostty PPA](https://github.com/mkasberg/ghostty-ubuntu). Approval also enables this persistent APT source, which can supply future updates.
- **macOS:** `brew-cask:ghostty` uses Homebrew.

Preview the same shared declaration manually:

```sh
MISE_GLOBAL_CONFIG_FILE="$HOME/.dotfiles/setup/mise.toml" mise -C / bootstrap packages apply --dry-run
```

Headless machines can decline the OS package offer; noninteractive bootstrap will not approve it. Mise leaves installed packages at their current version, unless explicitly asked to upgrade. If the PPA was added and is no longer wanted, remove `/etc/apt/sources.list.d/mise-ghostty.sources` manually.

## Manual verification

1. Open interactive Zsh, type `z n`, and verify the remainder of `nvim-plugins` is dimmed (when its target exists).
2. Press Right Arrow then Enter; it should navigate to the bookmarked directory.
3. Type an earlier non-bookmark command prefix; a history-based suggestion should appear.
4. Check `zi` and Tab completion, then test starting Zsh without the optional plugin.

## Zellij tab names

Inside an interactive Zellij session, the active tab follows the Git repository root (or current directory outside Git) on shell startup and directory changes. Outside Zellij nothing is renamed.

With these dotfiles on both machines, run `ssh pc` in Zellij. The tab shows
`ssh pc:folder` using the remote hostname and current directory, even inside
a Git repository. Disconnecting restores the previous tab name.

The local shell checks the pane title once a second using `jq` during interactive
SSH. A manually named pane can hide the remote title. Use `command ssh pc`
to bypass tracking.
