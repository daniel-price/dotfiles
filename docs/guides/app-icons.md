# Repair application icons (Linux)

A generic icon in the COSMIC switcher can mean a window's app identifier does not
match its installed desktop entry. Run:

```sh
,fix-app-icons
,fix-app-icons --apply
```

The first command is read-only. The second asks before each local override and
offers a choice for ambiguous matches. Existing matches are left alone.
No sudo is needed. The command copies the original desktop entry into
`$XDG_DATA_HOME/applications` (normally `~/.local/share/applications`) with a
corrected `StartupWMClass`, retaining the icon, launch command and actions.
Existing local entries are backed up before replacement. Delete a newly created
override, or restore its backup, to undo a repair.

Window discovery uses the optional `cos-cli info --json` on COSMIC, otherwise
X11/XWayland via `xprop` (with an `xwininfo` fallback). Native Wayland windows
cannot be enumerated by X11 utilities. If necessary, supply an observed
identifier and an installed desktop entry explicitly:

```sh
,fix-app-icons --app-id WINDOW_ID --desktop-id APP.desktop
,fix-app-icons --app-id WINDOW_ID --desktop-id APP.desktop --apply
```

## Create a missing launcher

For a window without an installed desktop entry, `--apply` offers to create one.
Enter the application name, launch command and icon (theme icon name or existing
absolute image path). Review the entire generated desktop entry and confirm
before it is written. The desktop ID and StartupWMClass use the detected window
identifier. Existing desktop IDs are never overwritten by this operation.

The launch command is parsed as executable and arguments, not executed as shell
code. For a development application, specify the project directory explicitly
in the arguments, e.g. `mise -C /absolute/project/path run run`. The executable
must exist; theme icon names are not checked. No command is launched during
creation. Delete the generated local desktop entry to undo it.

Overrides may need refreshing after app updates. Restart the affected
applications; COSMIC may need a session restart.
