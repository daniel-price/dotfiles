# Dotfiles

Personal development environment for Pop!_OS and macOS.

[Documentation](https://daniel-price.github.io/dotfiles/)

## Install

Requires Git, Bash and curl.

```sh
git clone https://github.com/daniel-price/dotfiles.git ~/.dotfiles
bash ~/.dotfiles/src/bin/,dotfiles bootstrap --no-update
```

## Manage the installation

| Command | Purpose |
| --- | --- |
| `,dotfiles bootstrap` | Update and provision Base |
| `,dotfiles profiles` | Select GitHub profiles and their dependencies |
| `,dotfiles modules` | Enable individual modules without a profile |
| `,dotfiles cleanup` | Preview an installation reset |

For an older installation, follow the [one-time upgrade](docs/getting-started/index.md#one-time-upgrade).

Press Tab after `,dotfiles ` or `,dotfiles bootstrap --` in Zsh. New executable
comma commands in `src/bin` with argc annotations are picked up in new shells.

For Bash, put `~/.dotfiles/src/bin` and `argc` on your PATH, then add
`source ~/.dotfiles/src/lib/completions.sh` to `~/.bashrc`.

## Development

```sh
bash dev/scripts/install-dev-tools.sh
mise -C dev run check
```

For a fresh start from an older layout, see [reset an existing installation](docs/getting-started/index.md#reset-an-existing-installation).
