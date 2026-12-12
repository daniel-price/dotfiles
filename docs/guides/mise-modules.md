# Mise modules

Select modules in `~/.config/mise/miserc.local.toml`:

| Machine | Contents |
| --- | --- |
| Work | `env = ["work"]` |
| Personal | `env = ["personal", "opencode"]` |
| Home server | `env = ["home-server", "opencode"]` |

Only `opencode` has a public optional module. It exposes the `,opencode` sandbox launcher, not native OpenCode.

```sh
mise config
mise ls --current
mise bootstrap --dry-run
mise bootstrap
```

## Private modules

Example machine-local configuration:

```toml
# ~/.config/mise/config.work.local.toml
[bootstrap.repos]
"~/src/approved-work-scripts" = { url = "git@github.com:APPROVED-OWNER/APPROVED-REPO.git", ref = "main" }

[env]
_.path = ["~/src/approved-work-scripts/bin"]
```

```sh
mise bootstrap repos apply --dry-run
mise bootstrap repos apply
```

Use authorised repositories only. Private module integration is pending validation. Removing an environment from the selection does not uninstall its resources.

[Mise documentation](https://mise.jdx.dev/bootstrap/modules.html)

## Discover profiles

Run `,profiles` after `gh auth login`. The picker lists non-archived repositories
you own named `.dotfiles-profile-<name>`, including private repos. Use lowercase
letters and digits separated by single hyphens. The built-in `opencode` name is reserved.

For example, `.dotfiles-profile-work` must contain `mise.work.toml` at its root.
Selecting it clones the repo into `~/.config/mise/conf.d/work` and offers to
add `work` to your existing environments. The same rule applies to `personal`
and `home-server`.

Review profile code before approving a clone, fast-forward update or activation.
Mise treats global configuration as trusted, so there is no separate trust prompt.
The command preserves existing environments and previews tools and dotfiles before
asking to install or apply changes. Unchanged profiles require no further approval.
Deselect a profile in the picker to disable it and review removal of its managed symlinks.
