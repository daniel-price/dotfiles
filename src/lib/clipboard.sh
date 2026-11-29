#!/usr/bin/env bash
# Clipboard strategies consume standard input without modifying its contents.

clipboard_copy_macos() {
    if command -v pbcopy >/dev/null 2>&1; then
        pbcopy
    else
        printf ',copy: pbcopy is unavailable.\n' >&2
        return 127
    fi
}

clipboard_copy_linux() {
    if [[ -n "${WAYLAND_DISPLAY:-}" ]] && command -v wl-copy >/dev/null 2>&1; then
        wl-copy
    elif [[ -n "${DISPLAY:-}" ]] && command -v xclip >/dev/null 2>&1; then
        xclip -selection clipboard
    else
        printf ',copy: no usable clipboard backend; install wl-clipboard (Wayland) or xclip (X11) and use a graphical session.\n' >&2
        return 127
    fi
}

clipboard_copy() {
    case "$1" in
    macos) clipboard_copy_macos ;;
    debian) clipboard_copy_linux ;;
    *)
        printf ',copy: unsupported platform: %s\n' "$1" >&2
        return 1
        ;;
    esac
}
