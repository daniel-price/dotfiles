#!/usr/bin/env python3
"""Consent and checksum tests for pinned mise installation in bootstrap."""
import os
import platform
import pty
import subprocess
import sys
import tempfile
from pathlib import Path

from confirmations import Confirm, Deny, communicate_confirmations

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "src/bin" / ",dotfiles"


def supported_host():
    if platform.system() == "Darwin":
        return True
    if platform.system() != "Linux":
        return False
    for release in (Path("/etc/os-release"), Path("/usr/lib/os-release")):
        if not release.is_file():
            continue
        fields = {}
        for line in release.read_text().splitlines():
            if "=" in line:
                key, value = line.split("=", 1)
                fields[key] = value.strip('"\'')
        return fields.get("ID") in {"debian", "ubuntu", "pop"} or any(
            name in fields.get("ID_LIKE", "").split()
            for name in ("debian", "ubuntu")
        )
    return False


if not supported_host():
    print("SKIP: pinned mise installer test (unsupported host)")
    raise SystemExit(0)

with tempfile.TemporaryDirectory(prefix="dotfiles-mise-installer-") as scratch:
    temp = Path(scratch)
    home = temp / "home"
    bin_dir = temp / "bin"
    home.mkdir()
    bin_dir.mkdir()
    log = temp / "actions.log"
    log.touch()

    (bin_dir / "zsh").write_text("#!/usr/bin/env bash\nexit 1\n")
    (bin_dir / "zsh").chmod(0o755)

    # This fixture tests the mise installer, not OS package installation. Keep
    # Homebrew and its planner isolated from the actual Mac even on repeat runs.
    if platform.system() == "Darwin":
        brew = bin_dir / "brew"
        brew.write_text("#!/usr/bin/env bash\nexit 99\n")
        brew.chmod(0o755)
        python = bin_dir / "python3"
        python.write_text("""#!/usr/bin/env bash
if [[ "$1" == */brew_packages.py ]]; then
    [[ "$#" == 3 && "$3" == plan ]] || exit 99
    printf '[]\\n'
    exit 0
fi
exec "$MOCK_REAL_PYTHON" "$@"
""")
        python.chmod(0o755)

    curl = bin_dir / "curl"
    curl.write_text("""#!/usr/bin/env bash
if [[ "$1" == --version ]]; then echo 'curl fake'; exit 0; fi
output=''
while [[ $# -gt 0 ]]; do
    case "$1" in
    --output) output=$2; shift 2 ;;
    *) shift ;;
    esac
done
[[ -n "$output" ]] || exit 2
echo 'download' >> "$MOCK_LOG"
cat > "$output" <<'INSTALLER'
#!/usr/bin/env sh
echo "installer:$MISE_VERSION:$MISE_INSTALL_PATH" >> "$MOCK_LOG"
mkdir -p "$(dirname "$MISE_INSTALL_PATH")"
cat > "$MISE_INSTALL_PATH" <<'MISE'
#!/usr/bin/env sh
if [ "$1" = --version ]; then echo '2026.11.9 fake'; fi
exit 0
MISE
chmod +x "$MISE_INSTALL_PATH"
INSTALLER
""")
    curl.chmod(0o755)

    for command in ("sha256sum", "shasum"):
        helper = bin_dir / command
        helper.write_text("""#!/usr/bin/env bash
file=${!#}
printf '%s  %s\n' "$MOCK_SHA256" "$file"
""")
        helper.chmod(0o755)

    log_dir = home / ".local/state/dotfiles/logs"
    env = dict(os.environ, HOME=str(home), XDG_STATE_HOME=str(home / ".local/state"),
               PATH=str(bin_dir) + ":/usr/bin:/bin", MOCK_LOG=str(log),
               MOCK_REAL_PYTHON=sys.executable,
               MOCK_SHA256="60adf5460b19a791b964c414a2fff9d46990c9f2b1dfc0e4ba8c2b865f882a2b")

    def run_tty(*answers):
        master, slave = pty.openpty()
        try:
            process = subprocess.Popen(
                ["bash", str(SCRIPT), "bootstrap", "--no-update"], cwd=temp, env=env, stdin=slave,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            out = communicate_confirmations(process, master, slave, *answers, timeout=20)
            return process.returncode, out
        finally:
            os.close(master)
            os.close(slave)

    target = home / ".local" / "bin" / "mise"
    refused = run_tty(Deny())
    assert refused[0] == 0 and not target.exists(), refused
    assert "later provisioning was skipped" in next(log_dir.iterdir()).read_text(), refused
    assert "[info]" not in refused[1], refused
    assert log.read_text() == "", log.read_text()

    env["MOCK_SHA256"] = "mismatch"
    mismatch = run_tty(Confirm())
    assert mismatch[0] != 0 and "SHA-256 did not match" in mismatch[1], mismatch
    assert not target.exists()

    env["MOCK_SHA256"] = "60adf5460b19a791b964c414a2fff9d46990c9f2b1dfc0e4ba8c2b865f882a2b"
    accepted = run_tty(Confirm(), Confirm(), Deny(), Deny())
    assert accepted[0] == 0, accepted
    assert target.exists(), accepted
    assert "installer:v2026.11.9:" in log.read_text(), log.read_text()
    before = log.read_text()
    prior_logs = set(log_dir.iterdir())
    repeated = subprocess.run(["bash", str(SCRIPT), "bootstrap", "--no-update"], cwd=temp, env=env,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True)
    assert repeated.returncode == 0, repeated.stdout
    [repeat_log] = set(log_dir.iterdir()) - prior_logs
    assert "Existing mise 2026.11.9" in repeat_log.read_text()
    assert "[info]" not in repeated.stdout
    assert log.read_text() == before, log.read_text()

    target.write_text("""#!/usr/bin/env sh
if [ "$1" = self-update ]; then
    echo "$*" >> "$MOCK_LOG"
    case "$MOCK_UPDATE" in
        fail) exit 1 ;;
        stale) exit 0 ;;
        succeed) touch "$HOME/updated" ;;
    esac
elif [ "$1" = --version ]; then
    if [ -f "$HOME/updated" ]; then echo '2026.11.9 fake'; else echo '2026.8.15 fake'; fi
elif [ ! -f "$HOME/updated" ]; then
    exit 1
fi
""")
    target.chmod(0o755)
    old = subprocess.run(["bash", str(SCRIPT), "bootstrap", "--no-update"], cwd=temp, env=env,
                         stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True)
    assert old.returncode != 0 and "2026.11.9 or newer" in old.stdout, old.stdout
    assert log.read_text() == before
    declined = run_tty(Deny())
    assert declined[0] != 0 and "2026.8.15" in declined[1], declined
    assert log.read_text() == before
    for mode, message in (("fail", "package manager"), ("stale", "still required")):
        env["MOCK_UPDATE"] = mode
        failed = run_tty(Confirm())
        assert failed[0] != 0 and message in failed[1], failed
    env["MOCK_UPDATE"] = "succeed"
    updated = run_tty(Confirm(), Deny(), Deny())
    assert updated[0] == 0 and (home / "updated").exists(), updated
    assert log.read_text()[len(before):].splitlines() == ["self-update --yes --no-plugins 2026.11.9"] * 3
    print("PASS: Mise installer consent, checksum, existing version and repeatability")
