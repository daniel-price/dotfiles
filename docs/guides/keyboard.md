# Caps Lock as Ctrl

Bootstrap offers this setting on COSMIC and macOS.

## COSMIC

From the dotfiles checkout:

```sh
bash src/lib/setup/keyboard.sh                  # preview
bash src/lib/setup/keyboard.sh --apply          # approve mapping
bash src/lib/setup/keyboard.sh --restore        # preview reversal
bash src/lib/setup/keyboard.sh --restore --apply # approve reversal
```

Restore changes only the original XKB options field, preserving edits to other
keyboard settings. It refuses if the options field has changed since apply.
The private recovery record is stored under
`${XDG_STATE_HOME:-~/.local/state}/dotfiles/keyboard/`.
Mappings applied before this feature or by another tool cannot be restored
automatically; use COSMIC Settings instead.

## macOS

```sh
bash src/lib/setup/keyboard.sh --apply
```

Automatic reversal is not implemented. Remove the dotfiles Caps Control
LaunchAgent and clear the mapping only if no unrelated mappings need preserving.
