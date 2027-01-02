#!/usr/bin/env python3
"""Opt-in, conflict and lifecycle tests without connecting to a media server."""
import os
import platform
import pty
import shlex
import subprocess
import tempfile
from pathlib import Path

from confirmations import Confirm, Deny, communicate_confirmations

ROOT = Path(__file__).resolve().parents[2]
COMMAND = ROOT / "src/bin" / ",media-tunnel"
UNIT = "dotfiles-media-tunnel.service"
SOURCE = ROOT / "src/modules/media-tunnel" / UNIT

if platform.system() != "Linux":
    print("SKIP: media tunnel service requires Linux")
    raise SystemExit(0)

# Ask OpenSSH to parse the actual service command without opening a socket.
line = next(line for line in SOURCE.read_text().splitlines() if line.startswith("ExecStart="))
args = shlex.split(line.split("=", 1)[1])
effective = subprocess.check_output([args[0], "-G", "-F", "/dev/null", *args[1:]], text=True)
for port in (9696, 8989, 7878, 8080, 6767, 8096):
    forwards = [line.replace("[", "").replace("]", "") for line in effective.splitlines()
                if line.startswith("localforward ")]
    assert f"localforward 127.0.0.1:{port} 127.0.0.1:{port}" in forwards, forwards
assert "batchmode yes" in effective and ("stricthostkeychecking true" in effective or "stricthostkeychecking yes" in effective)

with tempfile.TemporaryDirectory(prefix="dotfiles-media-tunnel-") as scratch:
    temp = Path(scratch)
    home = temp / "home"
    mock_bin = temp / "bin"
    home.mkdir()
    mock_bin.mkdir()
    ssh_dir = home / ".ssh"
    ssh_dir.mkdir(mode=0o700)
    config = ssh_dir / "config"
    unit_path = home / ".config/systemd/user" / UNIT
    state = temp / "state"
    log = temp / "actions"
    log.touch()
    env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"),
               PATH=str(mock_bin) + ":/usr/bin:/bin", MOCK_LOG=str(log),
               MOCK_STATE=str(state), TERM="dumb")
    for name, body in {
        "ssh": """#!/usr/bin/env bash
if [[ "$1" == -G ]]; then
    config="$HOME/.ssh/config"
    [[ -f "$config" ]] || config=/dev/null
    exec /usr/bin/ssh -G -F "$config" "$2"
fi
printf 'ssh %s\\n' "$*" >>"$MOCK_LOG"
[[ "${MOCK_SSH_FAIL:-0}" == 0 ]]
""",
        "systemctl": """#!/usr/bin/env bash
[[ "$1" == --user ]] || exit 2
shift
case "$1" in
    show-environment) ;;
    is-enabled)
        [[ -f "$MOCK_STATE" ]] || exit 1
        echo enabled ;;
    is-active) [[ -f "$MOCK_STATE" ]]; exit $? ;;
    *) printf 'systemctl %s\\n' "$*" >>"$MOCK_LOG";;
esac
case "$1" in
    enable) touch "$MOCK_STATE" ;;
    disable) rm -f "$MOCK_STATE" ;;
esac
""",
    }.items():
        file = mock_bin / name
        file.write_text(body)
        file.chmod(0o755)

    def run(*args, answers=None):
        argv = ["bash", str(COMMAND), *args]
        if answers is None:
            proc = subprocess.run(argv, cwd=temp, env=env, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  text=True, timeout=10)
            return proc.returncode, proc.stdout
        master, slave = pty.openpty()
        try:
            proc = subprocess.Popen(argv, cwd=temp, env=env, stdin=slave,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            output = communicate_confirmations(proc, master, slave, *answers, timeout=10)
            return proc.returncode, output
        finally:
            os.close(master)
            os.close(slave)

    host, user = "192.0.2.10", "example"
    install = ("install", host, user)
    original = "Host *\n    User fallback\n"
    config.write_text(original)
    config.chmod(0o600)
    assert run()[0] != 0 and not unit_path.exists()
    assert run(*install, answers=(Deny(),))[0] == 0
    assert config.read_text() == original and log.read_text() == ""

    result = run(*install, answers=(Confirm(), Deny()))
    assert result[0] == 0, result
    assert config.read_text().endswith(original)
    assert "Host media-server\n    HostName 192.0.2.10\n    User example\n" in config.read_text()
    assert not unit_path.exists() and not state.exists()

    env["MOCK_SSH_FAIL"] = "1"
    result = run(*install)
    assert result[0] != 0 and "Noninteractive SSH failed" in result[1], result
    assert not unit_path.exists()
    env.pop("MOCK_SSH_FAIL")

    result = run(*install, answers=(Confirm(),))
    assert result[0] == 0, result
    assert unit_path.is_symlink() and unit_path.resolve() == SOURCE
    assert state.exists()
    before = log.read_text()
    assert "systemctl enable --now " + UNIT in before
    assert run(*install)[0] == 0 and log.read_text() == before
    assert run("install", "192.0.2.99", user)[0] != 0 and log.read_text() == before
    assert run("restart")[0] == 0 and "systemctl restart " + UNIT in log.read_text()
    assert run("uninstall", answers=(Deny(),))[0] == 0 and unit_path.is_symlink()
    assert run("uninstall", answers=(Confirm(),))[0] == 0
    assert not unit_path.exists() and not state.exists()
    assert config.read_text().endswith(original)

    unit_path.write_text("unrelated")
    assert run(*install)[0] != 0 and unit_path.read_text() == "unrelated"
    assert run("uninstall")[0] != 0 and unit_path.read_text() == "unrelated"

print("PASS: media tunnel opt-in, repeatability, conflicts and cleanup")
