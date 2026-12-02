#!/usr/bin/env python3
"""Exercise COSMIC keyboard changes with a disposable HOME and real consent."""
import os
import platform
import pty
import subprocess
import tempfile
from pathlib import Path

from confirmations import Confirm, Deny, communicate_confirmations

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "src/lib/setup/platforms/keyboard/cosmic.sh"

if platform.system() != "Linux":
    print("SKIP: COSMIC keyboard tests require Linux")
    raise SystemExit(0)

with tempfile.TemporaryDirectory(prefix="dotfiles-keyboard-") as scratch:
    home = Path(scratch)
    config = home / ".config/cosmic/com.system76.CosmicComp/v1/xkb_config"
    config.parent.mkdir(parents=True)
    state = home / "state/dotfiles/keyboard/cosmic-options"
    env = dict(os.environ, HOME=str(home), XDG_STATE_HOME=str(home / "state"))
    original = '(\n    layout: "gb",\n    options: Some("compose:ralt"),\n)\n'
    config.write_text(original)

    def run(*args, answer=None):
        command = ["bash", str(SCRIPT), *args]
        if answer is None:
            return subprocess.run(command, env=env, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  text=True, timeout=15)
        master, slave = pty.openpty()
        try:
            proc = subprocess.Popen(command, env=env, stdin=slave,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            out = communicate_confirmations(proc, master, slave, answer, timeout=15)
            return subprocess.CompletedProcess(command, proc.returncode, out)
        finally:
            os.close(master)
            os.close(slave)

    preview = run()
    assert preview.returncode == 0 and "ctrl:nocaps" in preview.stdout
    assert config.read_text() == original and not state.exists()
    assert run("--apply", answer=Deny()).returncode == 0
    assert config.read_text() == original and not state.exists()

    applied = original.replace("compose:ralt", "compose:ralt,ctrl:nocaps")
    result = run("--apply", answer=Confirm())
    assert result.returncode == 0, result.stdout
    assert config.read_text() == applied and state.is_file()
    record = state.read_bytes()
    assert state.stat().st_mode & 0o077 == 0
    assert run("--apply").returncode == 0 and state.read_bytes() == record

    changed = applied.replace('"gb"', '"us"')
    config.write_text(changed)
    assert run("--restore").returncode == 0 and config.read_text() == changed
    assert run("--restore", "--apply", answer=Deny()).returncode == 0
    assert config.read_text() == changed and state.exists()
    config.write_text(changed.replace("compose:ralt,", ""))
    conflict = run("--restore", "--apply")
    assert conflict.returncode != 0 and state.exists()
    config.write_text(changed)
    result = run("--restore", "--apply", answer=Confirm())
    assert result.returncode == 0, result.stdout
    assert config.read_text() == original.replace('"gb"', '"us"')
    assert not state.exists() and run("--restore").returncode == 0

    config.write_text(applied)
    assert run("--apply").returncode == 0 and not state.exists()
    assert run("--restore", "--apply").returncode == 0
    assert config.read_text() == applied

    config.write_text(original.replace('Some("compose:ralt")', "None"))
    assert run("--apply", answer=Confirm()).returncode == 0
    assert run("--restore", "--apply", answer=Confirm()).returncode == 0
    assert 'options: None,' in config.read_text()

    print("PASS: COSMIC preview, consent, ownership, conflicts and reversible options")
