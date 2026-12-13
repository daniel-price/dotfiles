# Mise modules

## Select modules without a profile

Run `,dotfiles bootstrap` to link module configurations. Then run
`,dotfiles modules`, toggle modules with Space and press Enter. Review the
changes and installation prompts. Run `exec zsh` to refresh your shell.

For an OpenCode-only worker, select just `opencode`. No profile or GitHub
login is required. From a Git checkout, run `,opencode --dry-run` to check
the launcher. The first real launch offers to install Podman if needed.

The picker lists modules required by active profiles separately and locks
them. To release a dependency, deselect the profile in `,dotfiles profiles`
first. Disabling a module preserves installed tools and packages.

## Declare dependencies

Place an optional `modules.json` beside the profile's `mise.<name>.toml`.
Use a single array of module names. Examples follow.

| Profile | modules.json |
| --- | --- |
| Personal | `["aws", "opencode"]` |
| Work | `["aws"]` |
| Home server | `["opencode"]` |

The picker adds each module once, including for previously enabled profiles.
Declining the combined prompt leaves that profile's environment selection unchanged.
Removing a profile keeps shared modules enabled. Use `,dotfiles modules` to disable unused ones.

## Add a shared module

1. Declare tools, packages and environment variables in
   `src/modules/<name>/config.<name>.toml`. Use a lowercase kebab-case name.
2. Add the symlink to `~/.config/mise/config.<name>.toml` in `src/mise.toml`.
   Run `,dotfiles bootstrap` to apply it.
3. Add the name to a profile's `modules.json` and run `,dotfiles profiles`.

For setup that mise cannot perform, add an executable `install.sh` beside
the module config. The picker runs it once per enabled module after the
mise steps when profiles are selected. The script must check platform support
and existing installations, and ask before making changes. It inherits the
terminal. Exit 0 for no action, 10 for changes or 20 for declined work.
Other exit codes stop reconciliation. Only regular files in Base are eligible.
A standalone `mise.toml` does not register a module.

## Available modules

- [OpenCode](opencode.md) exposes the Linux sandbox launcher `,opencode`.
- AWS provides AWS CLI v2 and the Session Manager plugin. macOS uses the Homebrew
  cask. On Debian-based Linux the picker separately offers to verify and install
  the [signed AWS package](https://docs.aws.amazon.com/systems-manager/latest/userguide/install-plugin-linux-verify-signature.html).
  Keep credentials outside Git. Choose the account and region through your usual
  AWS configuration.

```sh
aws --version
session-manager-plugin --version
,lambda-logs exact-function-name
,download-layer trusted-layer 3 ./new-directory
```

The log command follows the default Lambda log group. The layer command extracts
a trusted archive into a new directory and refuses existing destinations.

## Discover profiles

Run `,dotfiles profiles` after `gh auth login`. The picker lists non-archived repositories
you own named `.dotfiles-profile-<name>`, including private repos. Use lowercase
letters and digits separated by single hyphens. Module names are reserved automatically.

For example, `.dotfiles-profile-work` must contain `mise.work.toml` at its root.
Selecting it clones the repo into `~/.config/mise/conf.d/work` and offers to
add `work` to your existing environments. The same rule applies to `personal`
and `home-server`.

Review profile code before approving a clone, fast-forward update or activation.
Mise treats global configuration as trusted, so there is no separate trust prompt.
The command preserves existing environments and previews tools and dotfiles before
asking to install or apply changes. Unchanged profiles require no further approval.
Deselect a profile in the picker to disable it and review removal of its managed symlinks.
