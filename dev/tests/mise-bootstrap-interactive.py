#!/usr/bin/env python3
"""PTY tests for native mise-based package and tool provisioning."""
import os
import platform
import pty
import re
import subprocess
import sys
import tomllib
import tempfile
from pathlib import Path

from confirmations import Confirm, Deny, communicate_confirmations

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "src/bin" / ",dotfiles"


def supported():
    if platform.system() == "Darwin":
        return True
    if platform.system() != "Linux":
        return False
    metadata = Path("/etc/os-release")
    if not metadata.exists():
        return False
    value = metadata.read_text()
    return any(s in value for s in ("ID=debian", "ID=ubuntu", "ID=pop", "ID_LIKE="))


if not supported():
    print("SKIP: native mise bootstrap (unsupported host)")
    raise SystemExit(0)

with tempfile.TemporaryDirectory(prefix="dotfiles-mise-native-") as scratch:
    base = Path(scratch)
    home = base / "home"
    bin_dir = base / "bin"
    state = base / "state"
    for directory in (home, bin_dir, state):
        directory.mkdir()
    log = base / "mise.log"
    log.touch()

    reviewed = tomllib.loads((ROOT / "src/mise.toml").read_text())["bootstrap"]["packages"]
    apt_pins = {key.removeprefix("apt:"): entry["version"]
                for key, entry in reviewed.items() if key.startswith("apt:")}
    os_release = base / "os-release"
    os_release.write_text("ID=pop\nUBUNTU_CODENAME=noble\n")
    # Simulate the real target even when running the offline fixture on Debian.
    brew_log = base / "brew.log"
    brew_log.touch()
    fake_brew = bin_dir / "brew"
    fake_brew.write_text("#!/usr/bin/env bash\nexit 99\n")
    fake_brew.chmod(0o755)
    fake_python = bin_dir / "python3"
    fake_python.write_text("""#!/usr/bin/env bash
if [[ "$1" == */apt_packages.py ]]; then
  exec "$MOCK_REAL_PYTHON" "$@" --os-release "$MOCK_OS_RELEASE"
fi
if [[ "$1" == */brew_packages.py ]]; then
  case "$3" in
    plan)
      if [[ -e "$MOCK_STATE/zsh" && -e "$MOCK_STATE/ghostty" && -e "$MOCK_STATE/bitwarden" ]]; then
        echo '[]'
      else
        echo '[{"name":"zsh"}]'
      fi
      ;;
    preview) echo 'raw package preview' ;;
    apply)
      printf '%s\\n' apply >> "$MOCK_BREW_LOG"
      echo 'raw package output'
      echo 'raw package diagnostic' >&2
      touch "$MOCK_STATE/zsh" "$MOCK_STATE/ghostty" "$MOCK_STATE/bitwarden"
      ;;
    *) exit 99 ;;
  esac
  exit 0
fi
exec "$MOCK_REAL_PYTHON" "$@"
""")
    fake_python.chmod(0o755)
    fake_dpkg = bin_dir / "dpkg"
    fake_dpkg.write_text("""#!/usr/bin/env bash
if [[ "$*" == "--print-architecture" ]]; then echo amd64; exit 0; fi
exec /usr/bin/dpkg "$@"
""")
    fake_dpkg.chmod(0o755)
    fake_dpkg_query = bin_dir / "dpkg-query"
    fake_dpkg_query.write_text("""#!/usr/bin/env bash
name="${!#}"
if [[ -f "$MOCK_STATE/$name" ]]; then
  printf 'ii \\t%s\\n' "$(cat "$MOCK_STATE/$name")"
else
  printf 'dpkg-query: no packages found matching %s\\n' "$name" >&2
  exit 1
fi
""")
    fake_dpkg_query.chmod(0o755)

    sudo_log = base / "sudo.log"
    sudo_log.touch()
    fake_sudo = bin_dir / "sudo"
    fake_sudo.write_text("""#!/usr/bin/env bash
[[ "$*" != "-n -v" ]] || exit 0
printf '%s\\n' "$*" >> "$MOCK_SUDO_LOG"
case "$*" in
  "-n apt-get update"* | "-n apt-get -o APT::Update::Error-Mode=any update") [[ ! -e "$MOCK_STATE/fail-apt-refresh" ]] ;;
  "-n apt-get -o APT::Get::allow-downgrades=false install -y "* | "-n apt -o APT::Get::allow-downgrades=false install -y "*)
    [[ ! -e "$MOCK_STATE/fail-apt-install" ]] ;;

  *) exit 90 ;;
esac
""")
    fake_sudo.chmod(0o755)

    fake_zsh = bin_dir / "zsh"
    fake_zsh.write_text("""#!/usr/bin/env bash
[[ -e "$MOCK_STATE/zsh" ]] || exit 1
echo 'zsh fake'
""")
    fake_zsh.chmod(0o755)

    # Simulate an existing unrelated mapping: bootstrap must leave it alone.
    fake_hidutil = bin_dir / "hidutil"
    fake_hidutil.write_text("""#!/usr/bin/env bash
if [[ "$*" == "property --get UserKeyMapping" ]]; then
    echo '{ "UserKeyMapping": [{ "HIDKeyboardModifierMappingSrc": 1, "HIDKeyboardModifierMappingDst": 2 }] }'
else
    exit 1
fi
""")
    fake_hidutil.chmod(0o755)

    # This bootstrap test must never download real assets, even if a future
    # prompt accidentally receives approval from a misaligned PTY fixture.
    fake_curl = bin_dir / "curl"
    fake_curl.write_text("""#!/usr/bin/env bash
echo 'Unexpected network access in offline bootstrap fixture' >&2
exit 99
""")
    fake_curl.chmod(0o755)

    fake_mise = bin_dir / "mise"
    fake_mise.write_text("""#!/usr/bin/env bash
if [[ "$1" == --version ]]; then echo '2026.11.9 fake'; exit 0; fi
printf '%s|%s\\n' "$MISE_GLOBAL_CONFIG_FILE" "$*" >> "$MOCK_LOG"
[[ "$1" == -C && "$2" == / ]] || exit 20
shift 2
missing_apt() {
    "$MOCK_REAL_PYTHON" - "$MISE_GLOBAL_CONFIG_FILE" "$MOCK_STATE" <<'PYTHON'
import sys, tomllib
from pathlib import Path
state = Path(sys.argv[2])
for key, entry in tomllib.loads(Path(sys.argv[1]).read_text())["bootstrap"]["packages"].items():
    if key.startswith("apt:"):
        name = key.removeprefix("apt:")
        current = state / name
        if not current.exists() or current.read_text().strip() != entry["version"]:
            print(name + "=" + entry["version"])
PYTHON
}
case "$*" in
  "bootstrap packages status --missing")
    if [[ "$MOCK_LINUX" == 1 ]]; then
      [[ -z "$(missing_apt)" && -e "$MOCK_STATE/bitwarden" ]] || exit 1
    else
      [[ -e "$MOCK_STATE/zsh" && -e "$MOCK_STATE/ghostty" ]] || exit 1
    fi
    ;;
  "bootstrap packages apply --dry-run")
    echo 'raw package preview'
    echo 'raw package preview warning' >&2
    exit 0
    ;;
  "bootstrap packages apply --yes")
    echo 'raw package output'
    echo 'raw package diagnostic' >&2
    if [[ "$MOCK_LINUX" == 1 ]]; then
      missing=$(missing_apt) || exit $?
      if [[ -n "$missing" ]]; then
        specs=()
        while IFS= read -r spec; do specs+=("$spec"); done <<< "$missing"
        if [[ -e "$MOCK_STATE/refresh-from-mise" ]]; then
          sudo apt-get update || exit $?
        fi
        sudo apt-get install -y "${specs[0]}" || exit $?
        if (( ${#specs[@]} > 1 )); then
          sudo apt install -y "${specs[@]:1}" || exit $?
        fi
        for spec in "${specs[@]}"; do
          printf '%s\\n' "${spec#*=}" > "$MOCK_STATE/${spec%%=*}"
        done
      fi
      touch "$MOCK_STATE/bitwarden"
    else
      touch "$MOCK_STATE/zsh" "$MOCK_STATE/ghostty"
    fi
    ;;
  "bootstrap repos apply --dry-run") echo 'raw repository preview'; exit 0 ;;
  "bootstrap repos apply --yes")
    case "$MISE_GLOBAL_CONFIG_FILE" in
      */syntax-highlighting.toml)
        mkdir -p "$HOME/.local/share/dotfiles/zsh-syntax-highlighting/.git"
        : > "$HOME/.local/share/dotfiles/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
        ;;
      */autosuggestions.toml)
        mkdir -p "$HOME/.local/share/dotfiles/zsh-autosuggestions/.git"
        : > "$HOME/.local/share/dotfiles/zsh-autosuggestions/zsh-autosuggestions.zsh"
        ;;
      */prompt.toml)
        mkdir -p "$HOME/.local/share/dotfiles/powerlevel10k/.git"
        : > "$HOME/.local/share/dotfiles/powerlevel10k/powerlevel10k.zsh-theme"
        ;;
      *) exit 22 ;;
    esac
    exit 0
    ;;
  "bootstrap repos status --missing")
    case "$MISE_GLOBAL_CONFIG_FILE" in
      */syntax-highlighting.toml)
        [[ -f "$HOME/.local/share/dotfiles/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ]]
        ;;
      */autosuggestions.toml)
        [[ -f "$HOME/.local/share/dotfiles/zsh-autosuggestions/zsh-autosuggestions.zsh" ]]
        ;;
      */prompt.toml)
        [[ -f "$HOME/.local/share/dotfiles/powerlevel10k/powerlevel10k.zsh-theme" ]]
        ;;
      *) exit 22 ;;
    esac
    ;;
  "ls --current --no-header --no-truncate")
    printf '%s\\n' "$MOCK_TOOL_ROWS"
    ;;
  "config get --file "*)
    key="${!#}"
    tool="${key#tools.}"
    tool="${tool#\\\"}"
    tool="${tool%\\\"}"
    while IFS='=' read -r name version; do
      if [[ "$name" == "$tool" ]]; then
        printf '%s\\n' "$version"
        exit 0
      fi
    done <<< "$MOCK_TOOL_PINS"
    exit 9
    ;;
  "install --dry-run-code "*)
    spec="$3"
    [[ -e "$MOCK_STATE/$spec" ]] && exit 0 || exit 1
    ;;
  "install "*)
    spec="$2"
    touch "$MOCK_STATE/$spec"
    ;;
  "dot status --json")
    printf '%s\\n' '{"files":[]}'
    ;;
  "exec -- jq -r "*)
    cat >/dev/null
    for target in "$HOME/.zshrc" "$HOME/.config/zellij/config.kdl" "$HOME/.config/ghostty/config"; do
      case "$target" in
        "$HOME/.zshrc") source="$MOCK_DOT_SOURCE" ;;
        "$HOME/.config/zellij/config.kdl") source="$MOCK_ZELLIJ_SOURCE" ;;
        *) source="$MOCK_GHOSTTY_SOURCE" ;;
      esac
      if [[ ! -e "$target" && ! -L "$target" ]]; then
        state=missing
      elif [[ -L "$target" && "$target" -ef "$source" ]]; then
        state=applied
      else
        state=differs
      fi
      if [[ "$state" == missing || "$state" == differs ]]; then
        printf '%s\\tsymlink\\t%s\\n' "$state" "$target"
      fi
    done
    ;;
  "dot status --missing")
    [[ -L "$HOME/.zshrc" && "$HOME/.zshrc" -ef "$MOCK_DOT_SOURCE" ]] || exit 1
    [[ -L "$HOME/.config/zellij/config.kdl" && "$HOME/.config/zellij/config.kdl" -ef "$MOCK_ZELLIJ_SOURCE" ]] || exit 1
    [[ -L "$HOME/.config/ghostty/config" && "$HOME/.config/ghostty/config" -ef "$MOCK_GHOSTTY_SOURCE" ]] || exit 1
    ;;
  "dot apply --dry-run"*)
    target="${@: -1}"
    if [[ "$*" == "dot apply --dry-run --force "* && "$target" == "$HOME/.config/zellij/config.kdl" ]]; then
      exit 0
    fi
    [[ ! -e "$target" && ! -L "$target" ]] || exit 17
    ;;
  "dot apply --yes "*)
    target="${@: -1}"
    [[ ! -e "$MOCK_STATE/fail-dot-apply" ]] || exit 18
    [[ ! -e "$target" && ! -L "$target" ]] || exit 17
    case "$target" in
      "$HOME/.zshrc") source="$MOCK_DOT_SOURCE" ;;
      "$HOME/.config/zellij/config.kdl") source="$MOCK_ZELLIJ_SOURCE" ;;
      "$HOME/.config/ghostty/config") source="$MOCK_GHOSTTY_SOURCE" ;;
      *) exit 19 ;;
    esac
    mkdir -p "$(dirname "$target")"
    ln -s "$source" "$target"
    ;;
  *) exit 21 ;;
esac
""")
    fake_mise.chmod(0o755)
    # Fake mise enumerates checked-in [tools] declarations; tests never need
    # an extra named-tool fixture when a new tool is added.
    pins = {}
    within_tools = False
    for item in (ROOT / "src/home/.config/mise/base-tools.toml").read_text().splitlines():
        if item.strip() == "[tools]":
            within_tools = True
            continue
        if item.startswith("["):
            within_tools = False
        if within_tools:
            match = re.fullmatch(r'([A-Za-z0-9_-]+)\s*=\s*"([^"]+)"', item.strip())
            if match:
                pins[match.group(1)] = match.group(2)
    assert pins, "machine manifest missing tool declarations"
    tool_rows = "\n".join(f"{name} {version} (missing)" for name, version in pins.items())
    tool_pins = "\n".join(f"{name}={version}" for name, version in pins.items())

    log_dir = home / ".local/state/dotfiles/logs"
    env = dict(os.environ, HOME=str(home), XDG_STATE_HOME=str(home / ".local/state"), PATH=str(bin_dir) + ":/usr/bin:/bin",
               MOCK_STATE=str(state), MOCK_LOG=str(log), MOCK_SUDO_LOG=str(sudo_log), MOCK_BREW_LOG=str(brew_log),
               MOCK_LINUX="1" if platform.system() == "Linux" else "0",
               MOCK_REAL_PYTHON=sys.executable, MOCK_OS_RELEASE=str(os_release),
               MOCK_DOT_SOURCE=str(ROOT / "src/home/.zshrc"),
               MOCK_ZELLIJ_SOURCE=str(ROOT / "src/home/.config" / "zellij" / "config.kdl"),
               MOCK_GHOSTTY_SOURCE=str(ROOT / "src/home/.config" / "ghostty" / "config"),
               MOCK_TOOL_ROWS=tool_rows, MOCK_TOOL_PINS=tool_pins)

    def run(*answers, step_failure=False):
        prior_logs = set(log_dir.glob("bootstrap-*"))
        if not answers:
            result = subprocess.run(["bash", str(SCRIPT), "bootstrap", "--no-update"], cwd=base, env=env,
                                    stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, text=True, check=False)
        else:
            master, slave = pty.openpty()
            try:
                proc = subprocess.Popen(["bash", str(SCRIPT), "bootstrap", "--no-update"], cwd=base, env=env,
                                        stdin=slave, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT)
                out = communicate_confirmations(proc, master, slave, *answers, timeout=20)
                result = subprocess.CompletedProcess([], proc.returncode, out)
            finally:
                os.close(master)
                os.close(slave)
        [run_log] = set(log_dir.glob("bootstrap-*")) - prior_logs
        result.diagnostics = run_log.read_text()
        lines = [line for line in result.stdout.splitlines() if line.strip()]
        summary = f"✗ Bootstrap failed (exit {result.returncode})."
        log_line = f"  Log: {run_log}"
        if result.returncode:
            assert lines[-2:] == [summary, log_line], result.stdout
            assert lines.count(summary) == 1 and lines.count(log_line) == 1, result.stdout
            lines = lines[:-2]
            if step_failure:
                # A failed package step intentionally displays its raw diagnostics.
                lines = lines[:next(i for i, line in enumerate(lines) if line.startswith("  Error output"))]
        else:
            assert not any(line.startswith("✗ Bootstrap failed") for line in lines), result.stdout
        for line in lines:
            if line.strip():
                assert (line.startswith(("✓ ", "✗ ", "! ", "→ ", "… "))
                        or (line.startswith("? ") and line.rstrip().endswith("[y/N]"))
                        or line in {f"  {name}@{version}" for name, version in pins.items()}), result.stdout
        return result

    target = home / ".zshrc"

    # One batch approval covers every missing tool. Declines are safe.
    declined = run(Deny(), Deny(), Deny())
    assert declined.returncode != 0, declined.stdout
    assert "! Declined: Install missing OS packages" in declined.stdout
    assert "! Declined: Install these mise tools" in declined.stdout
    assert "→ Missing mise tools:" in declined.stdout
    assert declined.stdout.count("? Install these mise tools?") == 1
    assert all(f"  {name}@{version}" in declined.stdout for name, version in pins.items())
    assert not list(state.iterdir()), declined.stdout
    assert "Skipped OS package installation" in declined.diagnostics and "Skipped neovim" in declined.diagnostics
    assert "Dotfiles: failed" in declined.stdout
    assert not any("dot apply --yes" in line for line in log.read_text().splitlines())
    assert not any("bootstrap packages apply --yes" in line for line in log.read_text().splitlines()), "Declining package consent must never install Ghostty or its PPA"

    assert sudo_log.read_text() == "", "Declining must not refresh APT"
    assert brew_log.read_text() == "", "Declining must not install Homebrew packages"
    refresh = "-n apt-get update -o APT::Update::Error-Mode=any"
    apt_get_install = "-n apt-get -o APT::Get::allow-downgrades=false install -y "
    apt_install = "-n apt -o APT::Get::allow-downgrades=false install -y "
    specs = [f"{name}={version}" for name, version in apt_pins.items()]
    apt_installs = [apt_get_install + specs[0], apt_install + " ".join(specs[1:])]

    if platform.system() == "Linux":
        # Stale or unreachable package sources must not permit an installation.
        (state / "fail-apt-refresh").touch()
        failed_refresh = run(Deny(), Confirm(), step_failure=True)
        assert failed_refresh.returncode != 0, failed_refresh.stdout
        assert "APT index refresh failed" in failed_refresh.diagnostics, failed_refresh.diagnostics
        assert sudo_log.read_text().splitlines() == [refresh]
        assert not (state / "zsh").exists()
        (state / "fail-apt-refresh").unlink()
        sudo_log.write_text("")

    # Already installed tools are neither offered nor reinstalled.
    existing = f"argc@{pins['argc']}"
    (state / existing).touch()
    approved = run(Confirm(), Confirm(), Confirm(), Deny(), Deny(), Deny(), Deny())
    assert approved.stdout.count("? Install these mise tools?") == 1
    assert f"  {existing}" not in approved.stdout
    assert all(f"  {name}@{version}" in approved.stdout for name, version in pins.items() if name != "argc")
    assert approved.returncode == 0, approved.stdout
    assert (state / "zsh").exists() and (state / "ghostty").exists() and (state / f"neovim@{pins['neovim']}").exists() and (state / f"zoxide@{pins['zoxide']}").exists(), (approved.stdout, log.read_text(), list(state.iterdir()), pins)
    if platform.system() == "Linux":
        assert (state / "wl-clipboard").exists(), approved.stdout
        assert sudo_log.read_text().splitlines() == [refresh, *apt_installs]
    else:
        assert sudo_log.read_text() == "", "macOS must never refresh APT"
    assert all((state / f"{name}@{version}").exists() for name, version in pins.items())
    assert not any(line.endswith(f"install {existing}") for line in log.read_text().splitlines())
    assert target.is_symlink() and target.resolve() == (ROOT / "src/home/.zshrc").resolve()
    zellij_target = home / ".config/zellij/config.kdl"
    assert zellij_target.is_symlink() and zellij_target.resolve() == (ROOT / "src/home/.config/zellij/config.kdl").resolve()
    ghostty_target = home / ".config/ghostty/config"
    assert ghostty_target.is_symlink() and ghostty_target.resolve() == (ROOT / "src/home/.config/ghostty/config").resolve()
    if platform.system() == "Linux":
        assert any(line.endswith("bootstrap packages apply --yes") for line in log.read_text().splitlines()), log.read_text()
    else:
        assert brew_log.read_text().splitlines() == ["apply"]
        assert not any("bootstrap packages" in line for line in log.read_text().splitlines())
    assert "Dotfiles: ok" in approved.stdout
    for label in ("~/.zshrc", "~/.config/zellij/config.kdl", "~/.config/ghostty/config"):
        assert f"✓ Applying {label}" in approved.stdout, approved.stdout
    assert "! Declined: Install these mise tools" not in approved.stdout
    assert "raw package preview" in approved.diagnostics
    assert "raw package output" in approved.diagnostics
    assert "raw package diagnostic" in approved.diagnostics
    assert "raw repository preview" in approved.diagnostics
    calls = log.read_text().splitlines()
    assert any("dot apply --dry-run" in line for line in calls)
    assert sum("dot apply --yes " in line for line in calls) == 3
    assert next(i for i, line in enumerate(calls) if "dot apply --yes " in line) > next(
        i for i, line in enumerate(calls) if line.endswith(f"install neovim@{pins['neovim']}")
    ), calls
    assert any(line.endswith(f"install zoxide@{pins['zoxide']}") for line in calls), calls
    assert any(line.endswith(f"install neovim@{pins['neovim']}") for line in calls), calls
    def reviewed_config_call(line):
        config, args = line.split("|", 1)
        if platform.system() == "Linux" and args.startswith("-C / bootstrap packages "):
            path = Path(config)
            return path.name == "mise.toml" and path.parent.name.startswith("dotfiles-apt-plan.")
        return line.startswith(str(ROOT / "src/mise.toml") + "|-C /")

    assert all(reviewed_config_call(line) for line in calls if "bootstrap repos" not in line), calls
    optional_repo_manifests = (
        str(ROOT / "src/lib/setup/prompt.toml"),
        str(ROOT / "src/lib/setup/autosuggestions.toml"),
        str(ROOT / "src/lib/setup/syntax-highlighting.toml"),
    )
    assert all(any(line.startswith(manifest + "|-C /") for manifest in optional_repo_manifests)
               for line in calls if "bootstrap repos" in line), calls
    assert any(line.startswith(str(ROOT / "src/lib/setup/autosuggestions.toml") + "|-C / bootstrap repos apply --dry-run")
               for line in calls), calls
    assert any(line.endswith("bootstrap repos apply --dry-run") for line in calls), calls
    assert not any("scripts/dev" in line for line in calls), calls

    dot_before_repeat = sum("dot apply --yes" in line for line in log.read_text().splitlines())
    brew_before_repeat = brew_log.read_text()
    packages_before_repeat = sum("bootstrap packages apply --yes" in line for line in log.read_text().splitlines())
    zoxide_before_repeat = sum(line.endswith(f"install zoxide@{pins['zoxide']}") for line in calls)
    # Simulate a tool removed between runs; noninteractive bootstrap must skip it.
    (state / f"zellij@{pins['zellij']}").unlink()
    before_repeat_sudo = sudo_log.read_text()
    repeated = run()
    assert sudo_log.read_text() == before_repeat_sudo, "No missing OS packages must not refresh APT"
    assert brew_log.read_text() == brew_before_repeat
    assert repeated.returncode == 0, repeated.stdout
    assert "Dotfiles: ok" in repeated.stdout
    assert "✓ Applying ~/" not in repeated.stdout, repeated.stdout
    assert sum("dot apply --yes" in line for line in log.read_text().splitlines()) == dot_before_repeat
    assert sum("bootstrap packages apply --yes" in line for line in log.read_text().splitlines()) == packages_before_repeat
    assert sum(line.endswith(f"install zoxide@{pins['zoxide']}") for line in log.read_text().splitlines()) == zoxide_before_repeat
    assert not (state / f"zellij@{pins['zellij']}").exists(), repeated.stdout
    assert f"Skipped zellij@{pins['zellij']}" in repeated.diagnostics
    assert f"  zellij@{pins['zellij']}" in repeated.stdout
    assert f"  zoxide@{pins['zoxide']}" not in repeated.stdout

    final = run(Confirm(), Deny(), Deny(), Deny(), Deny())
    assert final.stdout.count("? Install these mise tools?") == 1
    assert final.returncode == 0, final.stdout
    assert (state / f"zellij@{pins['zellij']}").exists()
    assert "Bootstrap complete" in final.stdout
    assert all((state / f"{name}@{version}").exists() for name, version in pins.items())

    if platform.system() == "Linux":
        # A missing Flatpak on its own must not refresh the APT index.
        (state / "bitwarden").unlink()
        before_sudo = sudo_log.read_text()
        flatpak_only = run(Confirm(), Deny(), Deny(), Deny(), Deny())
        assert flatpak_only.returncode == 0, flatpak_only.stdout
        assert (state / "bitwarden").exists()
        assert sudo_log.read_text() == before_sudo

        # If mise already refreshed the index when setting up a source, reuse it.
        (state / "wl-clipboard").unlink()
        (state / "refresh-from-mise").touch()
        before_sudo = len(sudo_log.read_text().splitlines())
        refreshed_by_mise = run(Confirm(), Deny(), Deny(), Deny(), Deny())
        assert refreshed_by_mise.returncode == 0, refreshed_by_mise.stdout
        assert sudo_log.read_text().splitlines()[before_sudo:] == [
            "-n apt-get -o APT::Update::Error-Mode=any update", apt_get_install + f"wl-clipboard={apt_pins['wl-clipboard']}"
        ]
        (state / "refresh-from-mise").unlink()

        # A security update already installed remains unchanged and unprompted.
        (state / "sqlite3").write_text("99.0\n")
        before_sudo = sudo_log.read_text()
        newer = run()
        assert newer.returncode == 0, newer.stdout
        assert "Keeping sqlite3 99.0" in newer.diagnostics
        assert sudo_log.read_text() == before_sudo
        assert (state / "sqlite3").read_text() == "99.0\n"

        # An older version can move to the reviewed pin, only after approval.
        (state / "sqlite3").write_text("1.0\n")
        old_pin = run(Deny(), Deny(), Deny(), Deny(), Deny())
        assert old_pin.returncode == 0, old_pin.stdout
        assert (state / "sqlite3").read_text() == "1.0\n"
        assert sudo_log.read_text() == before_sudo
        upgraded = run(Confirm(), Deny(), Deny(), Deny(), Deny())
        assert upgraded.returncode == 0, upgraded.stdout
        assert (state / "sqlite3").read_text().strip() == apt_pins["sqlite3"]

        # An unavailable exact pin is a failure, not permission to install latest.
        (state / "sqlite3").unlink()
        (state / "fail-apt-install").touch()
        before_sudo = len(sudo_log.read_text().splitlines())
        unavailable = run(Confirm(), step_failure=True)
        assert unavailable.returncode != 0, unavailable.stdout
        assert "no unreviewed version is substituted" in unavailable.stdout
        assert sudo_log.read_text().splitlines()[before_sudo:] == [
            refresh, apt_get_install + f"sqlite3={apt_pins['sqlite3']}"
        ]
        assert not (state / "sqlite3").exists()
        (state / "fail-apt-install").unlink()
        (state / "sqlite3").write_text(apt_pins["sqlite3"] + "\n")

    # Prompt is offered separately, after machine tools, with one approval.
    prompt_target = home / ".local/share/dotfiles/powerlevel10k"
    assert not prompt_target.exists()
    theme_approved = run(Confirm(), Deny(), Deny(), Deny())
    assert theme_approved.returncode == 0, theme_approved.stdout
    assert "Missing mise tools:" not in theme_approved.stdout
    assert (prompt_target / "powerlevel10k.zsh-theme").exists()
    # Font offer is tied to active Zsh prompt config, not a Ghostty executable.
    assert "Download and install 4 missing font" in theme_approved.stdout, theme_approved.stdout
    assert any(line.startswith(str(ROOT / "src/lib/setup/prompt.toml") + "|-C / bootstrap repos apply --yes")
               for line in log.read_text().splitlines()), log.read_text()
    # The second optional plugin has separate consent, and repeated installs are skipped.
    plugin_target = home / ".local/share/dotfiles/zsh-autosuggestions"
    assert not plugin_target.exists()
    plugin_approved = run(Deny(), Confirm(), Deny())
    assert plugin_approved.returncode == 0, plugin_approved.stdout
    assert (plugin_target / "zsh-autosuggestions.zsh").exists()
    assert any(line.startswith(str(ROOT / "src/lib/setup/autosuggestions.toml") + "|-C / bootstrap repos apply --yes")
               for line in log.read_text().splitlines()), log.read_text()
    highlight_approved = run(Deny(), Confirm())
    assert highlight_approved.returncode == 0, highlight_approved.stdout
    assert (home / ".local/share/dotfiles/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh").exists()
    before_prompt_repeat = sum("bootstrap repos apply --yes" in line for line in log.read_text().splitlines())
    prompt_repeat = run()
    assert prompt_repeat.returncode == 0
    assert sum("bootstrap repos apply --yes" in line for line in log.read_text().splitlines()) == before_prompt_repeat

    # An existing regular Zellij config is preserved and replaced with the
    # managed symlink after explicit approval. Repeated runs create no backups.
    zellij_target.unlink()
    zellij_target.write_text("existing default zellij config\n")
    before_backups = list(zellij_target.parent.glob("config.kdl.backup-*"))
    migrated = run(Confirm(), Deny(), Deny())
    assert migrated.returncode == 0, migrated.stdout
    assert any("dot apply --dry-run --force " in line for line in log.read_text().splitlines())
    backups = list(zellij_target.parent.glob("config.kdl.backup-*"))
    assert len(backups) == len(before_backups) + 1, backups
    assert backups[-1].read_text() == "existing default zellij config\n"
    assert zellij_target.is_symlink() and zellij_target.resolve() == (ROOT / "src/home/.config/zellij/config.kdl").resolve()
    run()
    assert len(list(zellij_target.parent.glob("config.kdl.backup-*"))) == len(backups)

    # A failed mise apply restores the moved regular file, retaining its data.
    zellij_target.unlink()
    zellij_target.write_text("restore me\n")
    (state / "fail-dot-apply").touch()
    failed = run(Confirm(), Deny(), Deny())
    assert failed.returncode != 0, failed.stdout
    assert zellij_target.is_file() and not zellij_target.is_symlink()
    assert zellij_target.read_text() == "restore me\n"
    assert "Restored " + str(zellij_target) + " after failed deployment" in failed.diagnostics
    (state / "fail-dot-apply").unlink()
    zellij_target.unlink()
    zellij_target.symlink_to(ROOT / "src/home/.config/zellij/config.kdl")

    # Foreign symlinks are left untouched, never forcibly repointed.
    foreign_kdl = base / "foreign.kdl"
    foreign_kdl.write_text("custom config\n")
    zellij_target.unlink()
    zellij_target.symlink_to(foreign_kdl)
    # A foreign symlink is deliberately not replaceable, so it must not
    # receive a 'yes' that could accidentally approve the later font prompt.
    foreign = run(*(Deny() for _ in range(len(pins) + 3)))
    assert foreign.returncode != 0, foreign.stdout
    assert zellij_target.is_symlink() and zellij_target.resolve() == foreign_kdl.resolve()
    assert "Skipped conflicting dotfile" in foreign.diagnostics
    zellij_target.unlink()
    zellij_target.symlink_to(ROOT / "src/home/.config/zellij/config.kdl")

    # An unrelated ~/.zshrc must not abort the remaining tool setup.
    target.unlink()
    target.write_text("personal shell setup\\n")
    before = len(log.read_text().splitlines())
    conflict = run()
    assert conflict.returncode != 0, conflict.stdout
    assert "Dotfiles: failed" in conflict.stdout
    assert target.read_text() == "personal shell setup\\n"
    assert not any("dot apply --yes" in line for line in log.read_text().splitlines()[before:])
    target.unlink()

    other = base / "other.zshrc"
    other.write_text("foreign symlink target\\n")
    target.symlink_to(other)
    conflict_link = run()
    assert conflict_link.returncode != 0, conflict_link.stdout
    assert target.is_symlink() and target.resolve() == other.resolve()
    assert "Dotfiles: failed" in conflict_link.stdout
    target.unlink()

    # Noninteractive runs preview the safe deployment but never approve it.
    before = len(log.read_text().splitlines())
    unattended = run()
    assert unattended.returncode != 0, unattended.stdout
    assert not target.exists()
    assert "Dotfiles: failed" in unattended.stdout
    assert any("dot apply --dry-run" in line for line in log.read_text().splitlines()[before:])
    assert not any("dot apply --yes " in line for line in log.read_text().splitlines()[before:])

    # An earlier mise cannot safely run the new bootstrap phases.
    fake_mise.write_text("#!/usr/bin/env bash\necho '2026.8.15 fake'\n")
    old = run()
    assert old.returncode != 0, old.stdout
    assert "2026.11.9 or newer" in old.stdout, old.stdout
    print("PASS: Native mise packages, Zsh/Zellij dotfiles, consent and tools")
