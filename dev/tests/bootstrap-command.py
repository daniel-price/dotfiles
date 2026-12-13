#!/usr/bin/env python3
"""Exercise ,dotfiles bootstrap without accessing any real Git remote or user setup."""

import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
LAUNCHER = ROOT / "src/bin/,dotfiles"

with tempfile.TemporaryDirectory(prefix="dotfiles-bootstrap-command-") as scratch:
    base = Path(scratch)
    checkout = base / "checkout"
    (checkout / "src/bin").mkdir(parents=True)
    (checkout / "src/lib/commands").mkdir(parents=True)
    (checkout / "src/lib/commands/bootstrap").write_text((ROOT / "src/lib/commands/bootstrap").read_text())
    (checkout / "src/lib/setup").mkdir(parents=True)
    (checkout / "src/lib").mkdir(parents=True, exist_ok=True)
    for library in ("common.sh", "logging.sh", "os.sh", "checksum.sh", "mise.sh", "nvim.sh", "dotfiles.sh", "config-backup.sh", "machine-tools.sh", "login-shell.sh"):
        (checkout / "src/lib" / library).write_text((ROOT / "src/lib" / library).read_text())
    (checkout / "src/bin/,dotfiles").write_text(LAUNCHER.read_text())
    (checkout / "src/lib/setup/update.sh").write_text("""#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$MOCK_UPDATE_LOG"
[[ "${MOCK_UPDATE_FAIL:-0}" == 0 ]] || exit 1
cat > "$MOCK_CHECKOUT/src/bin/,dotfiles" <<'BOOTSTRAP'
#!/usr/bin/env bash
[[ "$1" == bootstrap ]] || exit 16
shift
[[ "$1" == --no-update ]] || exit 17
printf 'bootstrap ran\\n' >> "$MOCK_BOOTSTRAP_LOG"
printf '%s\\n' "$*" >> "$MOCK_BOOTSTRAP_LOG"
BOOTSTRAP
""")
    (checkout / "src/lib/setup/bootstrap.sh").write_text("""#!/usr/bin/env bash
printf 'bootstrap ran\\n' >> "$MOCK_BOOTSTRAP_LOG"
""")
    bin_dir = base / "mock-bin"
    bin_dir.mkdir()
    git = bin_dir / "git"
    git.write_text("""#!/usr/bin/env bash
case "$*" in
    *"rev-parse --show-toplevel") printf '%s\\n' "$MOCK_CHECKOUT" ;;
    *"symbolic-ref --quiet --short HEAD") printf '%s\\n' "${MOCK_BRANCH:-main}" ;;
    *"rev-parse HEAD") printf '%s\\n' "${MOCK_HEAD:-new}" ;;
    *"rev-parse refs/remotes/origin/main") printf '%s\\n' "${MOCK_REMOTE_HEAD:-new}" ;;
    *"status --porcelain --untracked-files=all") printf '%s' "${MOCK_DIRTY:-}" ;;
    *) exit 2 ;;
esac
""")
    git.chmod(0o755)
    update_log = base / "update.log"
    bootstrap_log = base / "bootstrap.log"
    test_home = base / "home"
    test_home.mkdir()
    env = dict(os.environ, HOME=str(test_home), PATH=str(bin_dir) + os.pathsep + os.environ["PATH"],
               MOCK_CHECKOUT=str(checkout),
               MOCK_UPDATE_LOG=str(update_log), MOCK_BOOTSTRAP_LOG=str(bootstrap_log))
    env.pop("DOTFILES_BOOTSTRAP_SNAPSHOT", None)
    env.pop("DOTFILES_BOOTSTRAP_ROOT", None)

    def run(*args, **overrides):
        update_log.unlink(missing_ok=True)
        bootstrap_log.unlink(missing_ok=True)
        (checkout / "src/bin/,dotfiles").write_text(LAUNCHER.read_text())
        return subprocess.run(["bash", str(checkout / "src/bin/,dotfiles"), "bootstrap", *args],
                              env={**env, **overrides}, cwd=base,
                              stdin=subprocess.DEVNULL, capture_output=True,
                              text=True, timeout=10)

    helped = run("--help")
    assert helped.returncode == 0 and "Usage: ,dotfiles bootstrap" in helped.stdout, (helped.stdout, helped.stderr)
    assert not update_log.exists() and not bootstrap_log.exists()

    succeeded = run()
    assert succeeded.returncode == 0, succeeded.stderr
    assert "Bootstrap failed" not in succeeded.stderr
    assert update_log.read_text().splitlines() == ["--apply --require-current"]
    assert bootstrap_log.read_text().splitlines() == ["bootstrap ran", "--no-update"]

    verbose = run("--verbose")
    assert verbose.returncode == 0, verbose.stderr
    assert bootstrap_log.read_text().splitlines() == ["bootstrap ran", "--no-update --verbose"]

    for overrides in (
        {"MOCK_UPDATE_FAIL": "1"},
        {"MOCK_BRANCH": "feature"},
        {"MOCK_HEAD": "old"},
        {"MOCK_DIRTY": "?? unexpected"},
    ):
        failed = run(**overrides)
        assert failed.returncode != 0, (overrides, failed.stdout, failed.stderr)
        assert not bootstrap_log.exists(), overrides
        assert failed.stderr.count("✗ Bootstrap failed (exit 1).") == 1, failed.stderr
        assert "Log:" in failed.stderr, failed.stderr
        assert "\x1b[" not in failed.stderr, failed.stderr

    unknown = run("--unknown")
    assert unknown.returncode != 0
    assert "✗ Bootstrap failed (exit 1)." in unknown.stderr
    assert not update_log.exists() and not bootstrap_log.exists()

print("PASS: ,dotfiles bootstrap update-first handoff and failed/unclean update refusal")
