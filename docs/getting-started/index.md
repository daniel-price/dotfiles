# Getting started

Pop!_OS and macOS. Requires Git, Bash, curl and Python 3 (3.11+ on Linux, included on Pop!_OS 24.04). On macOS, install current Homebrew (6.0+) and the Xcode command-line tools before bootstrap.

## Install

```sh
git clone https://github.com/daniel-price/dotfiles.git ~/.dotfiles
bash ~/.dotfiles/src/bin/,dotfiles bootstrap --no-update
```

If mise is too old, bootstrap offers to update it to the pinned version without
changing plugins. Declining stops setup. `--no-update` skips only the Git update.

Bootstrap offers to set Zsh as your login shell if it is not already configured.
Approve the change, then reconnect to SSH or run `exec zsh -l` to load Zsh.
For remote provisioning, allocate a terminal with `ssh -t` so bootstrap can ask
for approval. An unavailable or unregistered Zsh, or a skipped login-shell
change, is shown explicitly in the bootstrap summary; rerun after resolving it.

See the [generated tool and package inventory](../guides/tools.md#platform-packages)
for the applications provisioned by bootstrap. Required package managers and
sources must be available before installing the reviewed packages. The exact
APT pins in `src/mise.toml` currently target Pop!_OS/Ubuntu 24.04 (Noble, amd64).
Bootstrap accepts newer installed versions, including security patches, without
downgrading. After approval it refreshes the APT index before installing missing
packages or upgrading older ones to reviewed versions, even with `--no-update`.
It never runs `apt upgrade` or installs another version if an exact pin is
unavailable. A Flatpak-only run does not refresh APT.

If an APT pin is unavailable, inspect `apt-cache policy PACKAGE` and review an
updated pin rather than forcing a downgrade or changing repositories. Although
Ubuntu publishes archive snapshots, the tested Pop!_OS mirrors and Ghostty PPA do not
advertise snapshot support; bootstrap does not change them or silently fall back
to unreviewed packages. Keep normal system security updates enabled.

The **Review APT pin updates** workflow checks ordinary publications weekly
(at least seven days old) and Ubuntu security publications daily (no age delay).
It verifies exact installations in disposable Noble amd64 containers against
the Ubuntu archive and the Pop!_OS Ubuntu mirror, then opens a review PR.
It never auto-merges or changes your host. If a pin disappears before its
replacement is eligible, bootstrap fails closed until an updated pin is reviewed.
Run the workflow manually from Actions to check sooner.

On macOS, the Base Homebrew pins are in `src/homebrew/pins.json` and its
checksum-verified formula/cask recipes. Bootstrap previews missing or older
packages, creates or refreshes its own local-only tap after approval, and
installs exact reviewed releases. It does not run `brew update`, force an
install, delete an existing app, or downgrade newer installations. Zsh builds
from source; Homebrew still resolves dependencies normally. An existing older
package from another tap may require manual migration if Homebrew rejects an
upgrade; no uninstall is performed automatically. If a download disappears,
installation fails rather than using latest. Optional-module packages retain
their existing policies.

The same manifest configures each package's official tap recipe, advisory
source (OSV ecosystem/package or GitHub repository with an optional package
name filter), app bundle for casks, and optional formula version extraction
pattern and CI dependencies. Add a compatible package by reviewing its recipe
and adding its entry to the manifest, without changing the updater or CI.
Automated proposals can change only the version, upstream commit/date,
checksum and existing recipe contents; package configuration requires a
manual review PR.

The **Review Homebrew pin updates** workflow proposes ordinary changes weekly
after seven days in the official tap, scans Homebrew/OSV and upstream GitHub
security advisories daily, and proposes newer confirmed fixes without the age
delay. It validates candidates on disposable Apple Silicon and Intel macOS
runners before opening a review PR; no automatic merge. Advisory coverage is
not complete, especially for casks: monitor vendor advisories and review
urgent releases manually. An unchanged version with a changed recipe requires
manual review. Ghostty's in-app automatic updater is disabled via its managed
configuration; Bitwarden keeps its built-in updates as a security safeguard.


## One-time upgrade

If your checkout predates `,dotfiles`, start from a clean `main` branch.
Review and approve the update before running the new command.

```sh
bash ~/.dotfiles/src/lib/setup/update.sh --apply --require-current &&
  bash ~/.dotfiles/src/bin/,dotfiles bootstrap --no-update
```

## Update

```sh
,dotfiles bootstrap
```

The updater shows changes to the Base machine manifest and exact tool pins before
asking to move the checkout. Bootstrap then separately asks to install missing
pinned versions; it does not run an unpinned `mise upgrade`. If local changes
block the update, bootstrap lists the affected files with their short Git status.

For an intentional tool version upgrade, change the pins in
`src/home/.config/mise/base-tools.toml` in a reviewed PR, merge it, and run
`,dotfiles bootstrap`. To review an already checked-out revision without moving it,
run `,dotfiles bootstrap --no-update`.

Use `,dotfiles bootstrap -v` or `,dotfiles bootstrap --verbose` to stream full command output. By default, bootstrap displays only task progress, ticks/crosses and interactive prompts. Confirmation prompts begin with `?`. Answered prompts are cleared on supported terminals: approvals give way to progress, while declines remain as a cross labelled `Declined`. Routine messages, package previews and subprocess diagnostics are written to private logs under `${XDG_STATE_HOME:-~/.local/state}/dotfiles/logs/`. After mise installs the pinned Gum version, eligible steps use a spinner that clears and becomes a tick or cross on the same line. Before Gum is installed (or if its renderer fails), the same steps use an animated Bash spinner. Non-TTY execution prints only completed statuses. Ctrl+C cancels the active step rather than triggering a renderer fallback. Provisioning itself needs no shell restart; a changed login shell takes effect in a new session. On Linux, sudo authenticates before the OS package installation spinner starts; expired authorisation fails rather than prompting behind the spinner. Homebrew and login-shell changes retain native authentication prompts. Secret-bearing commands must not use logged steps.

## Restore configuration after bootstrap

Bootstrap keeps conflicting files and symlinks as adjacent `.backup-*` files and records changes to mise-managed configuration links in a private run directory under `${XDG_STATE_HOME:-~/.local/state}/dotfiles/config-backups/`. No Git commits are made.

```sh
bash ~/.dotfiles/src/bin/,restore --list
bash ~/.dotfiles/src/bin/,restore RUN
bash ~/.dotfiles/src/bin/,restore RUN --apply
```

Replace RUN with the listed run ID. Preview is read-only; applying prompts for each target, restores original files and symlinks, and removes links that were absent before bootstrap. Changed targets are refused rather than overwritten. Retain the old checkout, adjacent backups and recovery records until migration is verified. Restore the newest relevant run first; do not run bootstrap and restore concurrently. If a crash occurs before the applied link is recorded, restore may refuse the target: inspect the adjacent backup and restore it manually. Backups from older bootstrap versions are not automatically indexed.

This is configuration recovery, not full system rollback: packages, login shell, Neovim checkout and plugin state, and optional setup/profile changes are outside its scope. To roll back Base pins, first make sure the checkout is clean. From the checkout,
inspect and select a known-good commit without resetting main:

```sh
git status --short
git log --oneline
git diff HEAD GOOD -- src/home/.config/mise/base-tools.toml src/mise.toml
git switch --detach GOOD
bash src/bin/,dotfiles bootstrap --no-update
```

Replace GOOD with a reviewed commit SHA that supports this bootstrap command.
This reselects and installs the old pinned Base tools if available; it does not
uninstall newer versions or undo OS package changes. Bootstrap can still fetch
the separate LazyVim checkout even with `--no-update`; it is not a Neovim rollback.
Profiles and other external components are also outside this procedure.
Return to current Base with `git switch main` and run `,dotfiles bootstrap --no-update`
to apply its pins again. Review each prompt. Do not use a separate worktree
for this procedure: managed symlinks should continue pointing into the normal
checkout.

## Modules

Use [`,dotfiles modules`](../guides/mise-modules.md#select-modules-without-a-profile)
to select standalone modules such as OpenCode without GitHub authentication.

## Profiles

Run `,dotfiles profiles` to select, update and activate [profiles](../guides/mise-modules.md#discover-profiles). Like bootstrap, it displays concise progress and confirmation prompts, retaining command output and installation previews in private `profiles-*` logs under `${XDG_STATE_HOME:-~/.local/state}/dotfiles/logs/`. Use `,dotfiles profiles -v` or `,dotfiles profiles --verbose` to see full command output. Review the preview in the log before approving installation or dotfile changes.

## Neovim

Bootstrap accepts HTTPS and SSH URLs for `daniel-price/lazyvim`. For a different origin, it offers to back up the clean checkout under `~/.config/nvim.backup-*/nvim` and install a fresh clone. Decline to skip Neovim. A failed clone leaves your checkout untouched. If Git lists local changes, commit or stash them before retrying.

Bootstrap syncs the [LazyVim configuration](https://github.com/daniel-price/lazyvim) and restores plugins from its lockfile. Close running Neovim sessions before bootstrapping. Approve the mise install of `tree-sitter` so Neovim can compile missing parsers. Plugin restoration, Mason tools and Tree-sitter parsers run in one headless session with a progress indicator; the tracked lockfile is not updated by bootstrap. If a Mason tool fails, bootstrap names the failed and missing packages on the terminal; installer details remain in the private log and `:MasonLog`.

```sh
,nvim-update
```

Updates plugins and commits/pushes the lockfile.

## Reset an existing installation

Use a fresh copy of the standalone cleanup command (it does not need the old checkout to be updated or mise to work):

```sh
reset=$(mktemp)
curl -fsSL https://raw.githubusercontent.com/daniel-price/dotfiles/main/src/bin/%2Ccleanup -o "$reset"
bash "$reset"
bash "$reset" --apply --remove-checkout
rm -f "$reset"
```

Review every removal. The reset removes known managed links even if broken, offers to remove managed optional components, and can remove a clean checkout. It preserves unrelated files, shared system packages, credentials and dirty repositories; exact pre-install state cannot be reconstructed without prior backups. Restore or move conflicting files before reinstalling. When the old checkout has been removed, use the Install commands above.
