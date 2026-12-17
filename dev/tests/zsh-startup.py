#!/usr/bin/env python3
"""Portable aliases and prompt startup with and without optional dependency."""
import os
import pty
import select
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ZSHRC = ROOT / "src/home/.zshrc"
ALIASES = ROOT / "src/home/.config/zsh/aliases.zsh"
PROMPT = ROOT / "src/home/.config/zsh/p10k.zsh"

assert ZSHRC.is_file() and ALIASES.is_file() and PROMPT.is_file()
assert "POWERLEVEL9K_CONFIG_FILE" in PROMPT.read_text()
assert "alias zj='zellij'" in ALIASES.read_text()
assert 'mise activate zsh' in ZSHRC.read_text()
assert 'source "$_dotfiles_zsh_dir/aliases.zsh"' in ZSHRC.read_text()
assert "profiles.zsh" not in ZSHRC.read_text()
assert "MISE_GLOBAL_CONFIG_FILE" not in ZSHRC.read_text()

assert 'source "$_dotfiles_zsh_dir/p10k.zsh"' in ZSHRC.read_text()
assert "git clone" not in ZSHRC.read_text()

zsh = shutil.which("zsh")
if not zsh:
    print("SKIP: Zsh startup runtime tests (zsh is not installed)")
    raise SystemExit(0)

with tempfile.TemporaryDirectory(prefix="dotfiles-zsh-startup-") as temporary:
    home = Path(temporary)
    (home / ".zshrc").symlink_to(ZSHRC)
    env = dict(os.environ, HOME=str(home), PATH="/usr/bin:/bin",
               TERM_PROGRAM="", USER="testuser")
    env.pop("MISE_GLOBAL_CONFIG_FILE", None)

    def run(expr, interactive=False, overrides=None):
        return subprocess.run([zsh, "-f", "-ic" if interactive else "-c",
                               f'source "$HOME/.zshrc"; {expr}'],
                              env=dict(env, **(overrides or {})),
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, timeout=15)

    # Native mise discovery needs no shell-level configuration override.
    native = run('print -r -- "MISE=${MISE_GLOBAL_CONFIG_FILE:-unset}"')
    assert native.returncode == 0 and "MISE=unset" in native.stdout, native.stdout
    custom = run('print -r -- "MISE=${MISE_GLOBAL_CONFIG_FILE:-unset}"',
                 overrides={"MISE_GLOBAL_CONFIG_FILE": "/tmp/custom-mise.toml"})
    assert custom.returncode == 0 and "MISE=/tmp/custom-mise.toml" in custom.stdout

    aliases = run("alias zj za zar g v r; alias '~'; print -r -- ZSH_READY")
    assert aliases.returncode == 0, aliases.stdout
    for snippet in ("zj=zellij", "za='zellij action'", "zar='zellij action rename-tab'",
                    "g=git", "v=nvim", "r=bin/rails", "cd ~", "ZSH_READY"):
        assert snippet in aliases.stdout, (snippet, aliases.stdout)

    # With no theme checkout, startup should not source a missing file or
    # try to clone/install anything; existing shell remains usable.
    absent = run("print -r -- ZSH_READY", interactive=True)
    assert absent.returncode == 0 and "ZSH_READY" in absent.stdout, absent.stdout
    assert "no such file" not in absent.stdout.lower(), absent.stdout

    # Real interactive startup (rather than sourcing after startup) must
    # preserve history and make it visible to a second shell before exit.
    history_env = dict(env, ZDOTDIR=str(home))
    history = run(
        '[[ "$HISTFILE" == "$HOME/.zsh_history" && '
        '-o sharehistory && -o histignorespace && '
        '$HISTSIZE -ge $SAVEHIST && $SAVEHIST -gt 0 ]]',
        interactive=True,
    )
    assert history.returncode == 0, history.stdout
    (home / ".zsh_history").write_text("print -r -- old_history_marker\n")
    first = subprocess.Popen(
        [zsh, "-i"], env=history_env, stdin=subprocess.PIPE,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    try:
        first.stdin.write("print -r -- shared_history_marker\n")
        first.stdin.flush()
        # SHARE_HISTORY writes the event before command execution. Poll a
        # bounded interval without closing the first interactive shell.
        for _ in range(100):
            if "shared_history_marker" in (home / ".zsh_history").read_text():
                break
            time.sleep(0.05)
        else:
            raise AssertionError("Live shell did not persist command history")
        second = subprocess.run(
            [zsh, "-i"], env=history_env,
            input="fc -l -n || exit 1\nexit 0\n", stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, timeout=15,
        )
        assert second.returncode == 0, second.stdout
        assert "old_history_marker" in second.stdout, second.stdout
        assert "shared_history_marker" in second.stdout, second.stdout
    finally:
        first.terminate()
        first.communicate(timeout=15)

    # Atuin is optional, runs only interactively, and leaves Up to Zsh.
    bin_dir = home / ".local/bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    atuin = bin_dir / "atuin"
    atuin.write_text(
        '#!/bin/sh\n'
        '[ "$*" = "init zsh --disable-up-arrow" ] || exit 1\n'
        'printf "typeset -g _DOTFILES_ATUIN_LOADED=yes\\n"\n'
    )
    atuin.chmod(0o755)
    atuin_loaded = run(
        'print -r -- "ATUIN=${_DOTFILES_ATUIN_LOADED:-off}"', interactive=True,
    )
    assert "ATUIN=yes" in atuin_loaded.stdout, atuin_loaded.stdout
    atuin_absent = run('print -r -- "ATUIN=${_DOTFILES_ATUIN_LOADED:-off}"')
    assert "ATUIN=off" in atuin_absent.stdout, atuin_absent.stdout

    # A fake theme at the declared location witnesses the source order.
    theme_dir = home / ".local/share/dotfiles/powerlevel10k"
    theme_dir.mkdir(parents=True)
    (theme_dir / "powerlevel10k.zsh-theme").write_text(
        "typeset -g _DOTFILES_P10K_THEME_LOADED=yes\n"
    )
    loaded = run(
        'print -r -- "THEME=$_DOTFILES_P10K_THEME_LOADED" '
        '"CONFIG=$POWERLEVEL9K_CONFIG_FILE"',
        interactive=True,
    )
    assert loaded.returncode == 0 and "THEME=yes" in loaded.stdout, loaded.stdout
    assert "p10k.zsh" in loaded.stdout, loaded.stdout

    vscode = run(
        'print -r -- "THEME=${_DOTFILES_P10K_THEME_LOADED:-off}"',
        interactive=True, overrides={"TERM_PROGRAM": "vscode"},
    )
    assert vscode.returncode == 0 and "THEME=off" in vscode.stdout, vscode.stdout

    # An installed plugin is sourced in interactive shells, not in scripts.
    plugin_dir = home / ".local/share/dotfiles/zsh-autosuggestions"
    plugin_dir.mkdir(parents=True)
    (plugin_dir / "zsh-autosuggestions.zsh").write_text(
        "typeset -g _DOTFILES_AUTOSUGGESTIONS_LOADED=yes\n"
        "_zsh_autosuggest_start() { :; }\n"
    )
    plugin = run(
        'print -r -- "PLUGIN=${_DOTFILES_AUTOSUGGESTIONS_LOADED:-off}" '
        '"STRATEGIES=${(j:,:)ZSH_AUTOSUGGEST_STRATEGY}"',
        interactive=True,
    )
    assert plugin.returncode == 0, plugin.stdout
    assert "PLUGIN=yes" in plugin.stdout, plugin.stdout
    assert "STRATEGIES=dotfiles_bookmarks,dotfiles_opencode,history" in plugin.stdout, plugin.stdout
    no_plugin = run('print -r -- "PLUGIN=${_DOTFILES_AUTOSUGGESTIONS_LOADED:-off}"')
    assert no_plugin.returncode == 0 and "PLUGIN=off" in no_plugin.stdout, no_plugin.stdout

    # Zellij renames on startup and directory changes, but never outside a session.
    zellij = bin_dir / "zellij"
    zellij.write_text(
        '#!/bin/sh\n'
        'printf "%s\\n" "$*" >> "$DOTFILES_TEST_ZELLIJ_LOG"\n'
    )
    zellij.chmod(0o755)
    log = home / "zellij.log"
    project = home / "project with spaces"
    project.mkdir()
    subprocess.run(["git", "init", "-q", str(project)], check=True)
    child = project / "child"
    child.mkdir()
    outside = home / "outside"
    outside.mkdir()
    test_env = {"ZELLIJ": "1", "DOTFILES_TEST_ZELLIJ_LOG": str(log)}
    renamed = run('cd "$HOME/project with spaces/child"; cd "$HOME/outside"',
                  interactive=True, overrides=test_env)
    assert renamed.returncode == 0, renamed.stdout
    assert log.read_text().splitlines()[-2:] == [
        "action rename-tab project with spaces", "action rename-tab outside"
    ], log.read_text()
    log.unlink()
    inactive = run('cd "$HOME/outside"', interactive=True,
                   overrides={**test_env, "ZELLIJ": ""})
    assert inactive.returncode == 0 and not log.exists(), inactive.stdout

    # Real PTY, fake SSH and Zellij. Ensure switching tabs cannot redirect a rename.
    master, slave = pty.openpty()

    def tty_run(expr, extra):
        return subprocess.run(
            [zsh, "-fic", f'source "$HOME/.zshrc"; {expr}'],
            env=dict(env, **extra), stdin=slave, stdout=slave, stderr=slave, timeout=10,
        )

    try:
        remote = tty_run('cd "$HOME/project with spaces/child"; _dotfiles_ssh_title',
                         {"SSH_CONNECTION": "fake", "HOST": "pc.example", "ZELLIJ": ""})
        assert remote.returncode == 0
        assert select.select([master], [], [], 1)[0]
        assert b"\033]2;ssh pc:child\007" in os.read(master, 8192)
        if shutil.which("jq", path=env["PATH"]):
            zellij.write_text("""#!/bin/sh
case "$2" in
list-panes)
    folder=$(cat "$HOME/folder" 2>/dev/null || echo first)
    echo '[{"id":1,"is_plugin":false,"tab_id":3,"title":"ssh wrong:other"},
           {"id":2,"is_plugin":false,"tab_id":7,"tab_name":"local name","title":"ssh pc:'"$folder"'"}]'
    ;;
*) echo "$*" >> "$DOTFILES_TEST_ZELLIJ_LOG" ;;
esac
""")
            ssh = bin_dir / "ssh"
            ssh.write_text("""#!/bin/sh
[ "$*" = "-p 2222 pc" ] || exit 2
for i in 1 2 3 4 5; do
    grep -q 'pc:first' "$DOTFILES_TEST_ZELLIJ_LOG" && echo second > "$HOME/folder"
    grep -q 'pc:second' "$DOTFILES_TEST_ZELLIJ_LOG" && exit 42
    sleep 1
done
exit 1
""")
            ssh.chmod(0o755)
            result = tty_run('ssh -p 2222 pc; rc=$?; sleep 0.3; exit "$rc"',
                             {**test_env, "ZELLIJ_PANE_ID": "2"})
            assert result.returncode == 42, log.read_text()
            assert log.read_text().splitlines()[1:] == [
                "action rename-tab-by-id 7 ssh pc:first",
                "action rename-tab-by-id 7 ssh pc:second",
                "action rename-tab-by-id 7 local name",
            ], log.read_text()
    finally:
        os.close(master)
        os.close(slave)

    print("PASS: Native mise Zsh startup, aliases, prompt and autosuggestions")

    highlight = home / ".local/share/dotfiles/zsh-syntax-highlighting"
    highlight.mkdir(parents=True)
    (highlight / "zsh-syntax-highlighting.zsh").write_text("typeset -g _DOTFILES_HIGHLIGHT_LOADED=yes\n")
    assert "HIGHLIGHT=yes" in run('print -r -- "HIGHLIGHT=${_DOTFILES_HIGHLIGHT_LOADED:-off}"', interactive=True).stdout
    assert "HIGHLIGHT=off" in run('print -r -- "HIGHLIGHT=${_DOTFILES_HIGHLIGHT_LOADED:-off}"').stdout
