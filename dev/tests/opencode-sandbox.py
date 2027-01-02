#!/usr/bin/env python3
"""Isolated rootless Podman launcher tests; synthetic Podman, never pull/build/run."""
import os
import pty
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from confirmations import Confirm, Deny, communicate_confirmations

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "src/modules" / "opencode" / "bin" / ",opencode"

with tempfile.TemporaryDirectory(prefix="dotfiles-agent-sandbox-") as scratch:
    # macOS temporary paths may use /var, while Git returns /private/var.
    base = Path(scratch).resolve()
    # Copy the repository's source files so tests can modify
    # container build inputs without affecting the original checkout.
    checkout = base / "dotfiles"
    shutil.copytree(ROOT / "src", checkout / "src", symlinks=True)
    subprocess.run(["git", "-C", str(checkout), "init", "-q"], check=True)
    ROOT = checkout
    SCRIPT = ROOT / "src/modules" / "opencode" / "bin" / ",opencode"
    home, project, sibling, bin_dir, state = (
        base / name for name in ("home", "project space", "other-repository", "bin", "state")
    )
    for path in (home, project, sibling, bin_dir, state):
        path.mkdir()
    (home / ".ssh").mkdir()
    (home / ".ssh" / "id_ed25519").write_text("fake test credential")
    (sibling / "secret.env").write_text("fake test secret")
    subprocess.run(["git", "-C", str(project), "init", "-q"], check=True)
    log = base / "podman.log"
    log.touch()

    podman = bin_dir / "podman"
    podman.write_text('''#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$MOCK_PODMAN_LOG"
case "$1" in
  --version) echo "podman (fake)" ;;
  info) printf '%s\\n' "${MOCK_ROOTLESS:-true}" ;;
  image)
    [[ "$2" == exists ]] || exit 30
    case "$3" in
      ghcr.io/*) [[ -e "$MOCK_STATE/base" ]] ;;
      localhost/*) [[ -e "$MOCK_STATE/${3##*/}" ]] ;;
      *) exit 31 ;;
    esac
    ;;
  pull) touch "$MOCK_STATE/base" ;;
  build)
    previous=
    for arg in "$@"; do
      if [[ "$previous" == --tag ]]; then
        touch "$MOCK_STATE/${arg##*/}"
      fi
      previous=$arg
    done
    if [[ "$*" == *"--tag localhost/dotfiles-opencode-sandbox:"* ]]; then
      touch "$MOCK_STATE/local"
    else
      touch "$MOCK_STATE/profile"
    fi
    ;;
  volume)
    [[ "$2" == exists ]] || exit 33
    [[ -f "$MOCK_STATE/$3" ]]
    ;;
  run)
    previous=
    for arg in "$@"; do
      if [[ "$previous" == --cidfile ]]; then
        printf '%064d\\n' 1 > "$arg"
      fi
      case "$arg" in
        dotfiles-opencode-data-*:/opencode-data:*) : > "$MOCK_STATE/${arg%%:*}" ;;
      esac
      previous=$arg
    done
    if [[ "${MOCK_EXIT_CODE:-0}" != 0 ]]; then
      stty -g > "$MOCK_STATE/terminal-before" || exit 35
      stty raw -echo || exit 36
      exit "$MOCK_EXIT_CODE"
    fi
    for arg in "$@"; do
      case "$arg" in
        /tmp/dotfiles-opencode-read-*:/tmp/host-ro* )
          snapshot=${arg%%:*}
          [[ -d "$snapshot" ]] || exit 40
          if [[ "$snapshot" == */content/0 ]]; then
            [[ -f "$snapshot/init.lua" && ! -L "$snapshot/init.lua" ]] || exit 41
            [[ ! -e "$snapshot/linked-key" ]] || exit 42
            original=${arg#*:/tmp/host-ro}
            original=${original%:ro,nosuid,nodev,noexec}
            printf '%s\\n' 'later host change' > "$original/init.lua"
            [[ "$(cat "$snapshot/init.lua")" == "-- synthetic config" ]] || exit 43
          fi
          ;;
      esac
    done
    printf '%s\\n' 'AGENT_MOCK_LAUNCHED'
    ;;
  inspect) printf 'exited %s %s\\n' "${MOCK_EXIT_CODE:-0}" "${MOCK_OOM:-false}" ;;
  rm) [[ "$#" == 2 && "$2" =~ ^[a-f0-9]{64}$ ]] || exit 34 ;;
  *) exit 32 ;;
esac
''')
    podman.chmod(0o755)
    uname = bin_dir / "uname"
    uname.write_text('''#!/usr/bin/env bash
if [[ "$1" == -s ]]; then echo "${MOCK_KERNEL:-Linux}"; else /usr/bin/uname "$@"; fi
''')
    uname.chmod(0o755)
    fake_id = bin_dir / "id"
    fake_id.write_text('''#!/usr/bin/env bash
case "$1" in -u) echo 1000 ;; -g) echo 1000 ;; *) /usr/bin/id "$@" ;; esac
''')
    fake_id.chmod(0o755)

    # Scanner integration is exercised with a deterministic offline test double;
    # no network namespaces or installed Gitleaks binary required by this suite.
    unshare = bin_dir / "unshare"
    unshare.write_text('''#!/usr/bin/env bash
[[ "$1 $2 $3 $4" == "--user --map-current-user --net --" ]] || exit 99
shift 4
exec "$@"
''')
    unshare.chmod(0o755)
    scanner = bin_dir / "gitleaks"
    scanner.write_text(f'''#!{sys.executable}
import sys
from pathlib import Path
args = sys.argv[1:]
assert args[0] == "dir" and "--redact=100" in args
assert "--ignore-gitleaks-allow" in args
assert "--max-decode-depth=2" in args and "--exit-code=42" in args
root = Path(args[-1])
assert Path(args[args.index("--config") + 1]).parent == root.parent
assert not Path(args[args.index("--gitleaks-ignore-path") + 1]).stat().st_size
for file in root.rglob("*"):
    if file.is_file():
        data = file.read_text()
        if "MOCK_SCANNER_ERROR" in data:
            sys.exit(3)
        if "ghp_" in data or "PRIVATE KEY" in data:
            print("synthetic finding must never appear in launcher output")
            sys.exit(42)
''')
    scanner.chmod(0o755)

    env = dict(os.environ)
    env.update({"HOME": str(home), "PATH": str(bin_dir) + os.pathsep + os.environ["PATH"],
                "MOCK_PODMAN_LOG": str(log), "MOCK_STATE": str(state)})

    def run(args=(), *, answers=None, overrides=None):
        actual = {**env, **(overrides or {})}
        cmd = ["bash", str(SCRIPT), "--project", str(project), *args]
        if answers is None:
            return subprocess.run(cmd, env=actual, cwd=base, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  text=True, timeout=10, check=False)
        master, slave = pty.openpty()
        try:
            terminal_snapshot = state / "terminal-before"
            if terminal_snapshot.exists():
                terminal_snapshot.unlink()
            proc = subprocess.Popen(cmd, cwd=base, env=actual, stdin=slave,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            stdout = communicate_confirmations(proc, master, slave, *answers, timeout=10)
            # Bash's confirmation reads can change PTY attributes on macOS.
            # Compare with the terminal state at agent launch, not before
            # the first confirmation prompt.
            if actual.get("MOCK_EXIT_CODE", "0") != "0":
                assert terminal_snapshot.is_file(), stdout
                before = terminal_snapshot.read_text().strip()
                after = subprocess.check_output(["stty", "-g"], stdin=slave,
                                                text=True).strip()
                assert before == after, (before, after, stdout)
            return subprocess.CompletedProcess(cmd, proc.returncode, stdout)
        finally:
            os.close(master)
            os.close(slave)

    def operations():
        return log.read_text().splitlines()

    assert run(["--help"]).returncode == 0
    assert run(["--untrusted-flag"]).returncode != 0
    for invalid in (["-s"], ["-s", "--privileged"], ["-s", "invalid"],
                    ["-s", "ses_test", "-c"], ["--continue", "--continue"]):
        assert run(invalid).returncode != 0, invalid
    preview = run(["--dry-run", "-s", "ses_test"])
    assert preview.returncode == 0 and "Read-only preview" in preview.stdout, preview.stdout
    assert not operations(), operations()

    # Fail closed before touching Podman for invalid project scopes and shell vars.
    assert run(["--project", str(home)]).returncode != 0
    assert run(["--project", str(sibling)]).returncode != 0
    assert run(["--credential-env", "HOME"]).returncode != 0
    assert run(["--credential-env", "OPENAI_API_KEY"]).returncode != 0
    assert run([], overrides={"MOCK_KERNEL": "Darwin"}).returncode != 0
    assert not operations(), operations()

    # Refuse linked worktrees (whose .git metadata could be outside the mount).
    worktree = base / "linked-worktree"
    worktree.mkdir()
    (worktree / ".git").write_text("gitdir: /not/a/git/dir")
    assert run(["--project", str(worktree)]).returncode != 0
    assert not operations(), operations()

    rootful = run([], overrides={"MOCK_ROOTLESS": "false"})
    assert rootful.returncode != 0 and "not rootless" in rootful.stdout
    assert not any("pull " in line or "run " in line for line in operations())
    log.write_text("")

    missing = run(["--continue"], answers=())
    assert missing.returncode != 0 and "No saved OpenCode data" in missing.stdout, missing.stdout
    assert not any(line.startswith(("pull ", "build ", "run ")) for line in operations())
    log.write_text("")

    # Piped yes and unattended execution must not approve any image changes.
    piped = subprocess.run(["bash", str(SCRIPT), "--project", str(project)],
                           input="yes\n" * 3, text=True, cwd=base, env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=10)
    assert piped.returncode != 0 and not any("pull " in line for line in operations())
    log.write_text("")

    declined = run(answers=(Deny(),))
    assert declined.returncode == 0 and "Declined image pull" in declined.stdout
    assert not (state / "base").exists() and not (state / "local").exists()
    assert not any(line.startswith(("pull ", "build ", "run ")) for line in operations())
    log.write_text("")

    approved = run(["--credential-env", "OPENAI_API_KEY"], answers=(Confirm(), Confirm(), Confirm()),
                   overrides={"OPENAI_API_KEY": "synth-token-not-real"})
    assert approved.returncode == 0, approved.stdout
    assert "AGENT_MOCK_LAUNCHED" in approved.stdout
    assert (state / "base").exists() and (state / "local").exists()
    calls = operations()
    assert sum(line.startswith("pull ") for line in calls) == 1, calls
    assert sum(line.startswith("build ") for line in calls) == 1, calls
    assert any("--build-arg MISE_IMAGE=ghcr.io/jdx/mise:" in line
               and "--build-arg OPENCODE_VERSION=2.4.5" in line for line in calls), calls
    launch = next(line for line in calls if line.startswith("run "))
    for required in ("--userns=keep-id", "--cap-drop=ALL", "--security-opt=no-new-privileges",
                     "--read-only", "--cidfile", "--pull=never", "--pids-limit=256",
                     "--memory=4g", "--workdir /workspace", "--env HOME=/tmp",
                     "--env OPENAI_API_KEY", f"--volume {project.resolve()}:/workspace:rw"):
        assert required in launch, (required, launch)
    state_mount = next(part for part in launch.split() if part.endswith(":/opencode-data:rw,U,nocopy"))
    assert state_mount.startswith("dotfiles-opencode-data-") and "--env XDG_DATA_HOME=/opencode-data" in launch
    dev_mount = next(part for part in launch.split() if part.endswith(":/opencode-dev:rw,U,nocopy"))
    assert dev_mount.startswith("dotfiles-opencode-dev-")
    assert "--env MISE_TRUSTED_CONFIG_PATHS=/workspace" in launch
    assert "--env XDG_CACHE_HOME=/opencode-dev/cache" in launch
    assert launch.count("--volume ") == 3
    # The CID file is a host-side Podman option, not a mounted path.
    runtime_args = launch.split(" --interactive ", 1)[1]
    for forbidden in (str(home), str(sibling), ".ssh", "docker.sock", "synth-token-not-real"):
        assert forbidden not in runtime_args, (forbidden, launch)
    assert not any("synth-token-not-real" in line for line in calls), calls
    assert " --rm " not in launch
    assert next(i for i, line in enumerate(calls) if line.startswith("inspect ")) < next(
        i for i, line in enumerate(calls) if line.startswith("rm "))
    diagnostics = home / ".local/state/dotfiles/logs"
    assert not list(diagnostics.glob("opencode-*")), "successful run left diagnostic files"

    for exit_code, oom in ((139, "false"), (137, "true")):
        log.write_text("")
        crashed = run(answers=(Confirm(),), overrides={
            "MOCK_EXIT_CODE": str(exit_code), "MOCK_OOM": oom})
        assert crashed.returncode == exit_code, crashed.stdout
        assert f"OpenCode exit code {exit_code}" in crashed.stdout, crashed.stdout
        if exit_code == 139:
            assert "SIGSEGV" in crashed.stdout
        assert f"exited {exit_code} {oom}" in crashed.stdout, crashed.stdout
        calls = operations()
        assert next(i for i, line in enumerate(calls) if line.startswith("inspect ")) < next(
            i for i, line in enumerate(calls) if line.startswith("rm "))
        files = list(diagnostics.glob("opencode-*/diagnostics.log"))
        assert any(f"exit_code={exit_code}\n" in file.read_text()
                   and f"container_state=exited {exit_code} {oom}\n" in file.read_text()
                   for file in files)
        assert all(file.stat().st_mode & 0o077 == 0 and
                   file.parent.stat().st_mode & 0o077 == 0 for file in files)

    log.write_text("")
    declined_trust = run(answers=(Deny(),))
    assert declined_trust.returncode == 0 and "Declined agent launch" in declined_trust.stdout
    assert not any(line.startswith("run ") for line in operations()), operations()

    log.write_text("")
    repeated = run(answers=(Confirm(),))
    assert repeated.returncode == 0 and "AGENT_MOCK_LAUNCHED" in repeated.stdout
    assert not any(line.startswith(("pull ", "build ")) for line in operations())
    assert sum(line.startswith("run ") for line in operations()) == 1

    for flags, expected in ((["-s", "ses_test"], "--session ses_test"),
                            (["--session", "ses_test"], "--session ses_test"),
                            (["-c"], "--continue"), (["--continue"], "--continue")):
        log.write_text("")
        resumed = run(flags, answers=(Confirm(),))
        assert resumed.returncode == 0, resumed.stdout
        launch = next(line for line in operations() if line.startswith("run "))
        assert state_mount in launch and dev_mount in launch and launch.endswith(expected), launch
        assert not any(line.startswith(("pull ", "build ")) for line in operations())

    # A second checkout has no access to the first checkout's state.
    subprocess.run(["git", "-C", str(sibling), "init", "-q"], check=True)
    log.write_text("")
    missing = run(["--project", str(sibling), "-c"], answers=())
    assert missing.returncode != 0 and "No saved OpenCode data" in missing.stdout
    other = run(["--project", str(sibling)], answers=(Confirm(),))
    assert other.returncode == 0, other.stdout
    launch = next(line for line in operations() if line.startswith("run "))
    assert state_mount not in launch and dev_mount not in launch

    # Profiles extend the shared image without changing the runtime mount policy.
    profile = base / "personal"
    context = profile / "containers" / "opencode"
    context.mkdir(parents=True)
    (context / "Containerfile").write_text("ARG OPENCODE_IMAGE\nFROM ${OPENCODE_IMAGE}\n")
    log.write_text("")
    args = ["--profile-dir", str(profile)]
    assert run(["--profile-dir", str(sibling), "--dry-run"]).returncode != 0
    preview = run([*args, "--dry-run"])
    assert preview.returncode == 0 and "dotfiles-opencode-personal:" in preview.stdout
    assert not operations(), operations()

    declined_profile = run(args, answers=(Deny(),))
    assert declined_profile.returncode == 0 and "Declined profile image build" in declined_profile.stdout
    assert not (state / "profile").exists()
    assert not any(line.startswith(("build ", "run ")) for line in operations())

    log.write_text("")
    approved_profile = run(args, answers=(Confirm(), Confirm()))
    assert approved_profile.returncode == 0, approved_profile.stdout
    calls = operations()
    build = next(line for line in calls if line.startswith("build "))
    assert "--build-arg OPENCODE_IMAGE=localhost/dotfiles-opencode-sandbox:" in build, build
    launch = next(line for line in calls if line.startswith("run "))
    assert "localhost/dotfiles-opencode-personal:" in launch, launch
    assert state_mount not in launch
    assert dev_mount not in launch
    assert launch.count("--volume ") == 3 and f"--volume {project.resolve()}:/workspace:rw" in launch
    assert str(profile) not in launch

    log.write_text("")
    repeated_profile = run(args, answers=(Confirm(),))
    assert repeated_profile.returncode == 0 and "AGENT_MOCK_LAUNCHED" in repeated_profile.stdout
    assert not any(line.startswith(("pull ", "build ")) for line in operations())

    # Cache by actual image tag, not just by image family. File timestamps
    # alone are not build changes; edits to either context are.
    def image_tag(output):
        return output.split("local image: ", 1)[1].split(".\n", 1)[0]

    base_context = ROOT / "src/modules/opencode"
    initial_shared = image_tag(run(["--dry-run"]).stdout)
    initial_profile = image_tag(run([*args, "--dry-run"]).stdout)
    profile_mount = next(part for part in launch.split()
                         if part.endswith(":/opencode-data:rw,U,nocopy"))
    os.utime(base_context / "Containerfile", (1, 1))
    os.utime(context / "Containerfile", (1, 1))
    assert image_tag(run(["--dry-run"]).stdout) == initial_shared
    assert image_tag(run([*args, "--dry-run"]).stdout) == initial_profile

    # Hidden files, nested inputs, file modes and symlink targets are inputs.
    nested = context / ".nested"
    nested.mkdir()
    payload = nested / "payload"
    payload.write_text("nested input")
    nested_tag = image_tag(run([*args, "--dry-run"]).stdout)
    assert nested_tag != initial_profile
    payload.chmod(0o755)
    executable_tag = image_tag(run([*args, "--dry-run"]).stdout)
    assert executable_tag != nested_tag
    link = context / "link"
    link.symlink_to(".nested/payload")
    linked_tag = image_tag(run([*args, "--dry-run"]).stdout)
    assert linked_tag != executable_tag
    link.unlink()
    link.symlink_to("Containerfile")
    assert image_tag(run([*args, "--dry-run"]).stdout) != linked_tag
    link.unlink()
    shutil.rmtree(nested)
    assert image_tag(run([*args, "--dry-run"]).stdout) == initial_profile

    (context / "extra.txt").write_text("profile build input")
    changed_profile = image_tag(run([*args, "--dry-run"]).stdout)
    assert changed_profile != initial_profile
    assert image_tag(run(["--dry-run"]).stdout) == initial_shared
    log.write_text("")
    rebuilt = run([*args, "-c"], answers=(Confirm(), Confirm()))
    assert rebuilt.returncode == 0, rebuilt.stdout
    builds = [line for line in operations() if line.startswith("build ")]
    assert len(builds) == 1 and f"--tag {changed_profile} " in builds[0], builds
    assert any(line.startswith("run ") and profile_mount in line and line.endswith("--continue")
               for line in operations())

    config = base_context / "opencode.json"
    config.write_text(config.read_text() + "\n")
    changed_shared = image_tag(run(["--dry-run"]).stdout)
    dependent_profile = image_tag(run([*args, "--dry-run"]).stdout)
    assert changed_shared != initial_shared and dependent_profile != changed_profile
    log.write_text("")
    rebuilt = run([*args, "-c"], answers=(Confirm(), Confirm(), Confirm()))
    assert rebuilt.returncode == 0, rebuilt.stdout
    builds = [line for line in operations() if line.startswith("build ")]
    assert len(builds) == 2, builds
    assert f"--tag {changed_shared} " in builds[0], builds
    assert f"--build-arg OPENCODE_IMAGE={changed_shared} " in builds[1], builds
    assert f"--tag {dependent_profile} " in builds[1], builds
    assert any(line.startswith("run ") and profile_mount in line and line.endswith("--continue")
               for line in operations())

    log.write_text("")
    cached = run(["-c"], answers=(Confirm(),))
    assert cached.returncode == 0, cached.stdout
    assert not any(line.startswith(("pull ", "build ")) for line in operations())
    assert any(line.startswith("run ") and state_mount in line and line.endswith("--continue")
               for line in operations())

    # Explicit read-only host paths require validation and separate approval.
    log.write_text("")
    read_dir = home / ".config" / "nvim"
    read_dir.mkdir(parents=True)
    (read_dir / "init.lua").write_text("-- synthetic config")
    (read_dir / "linked-key").symlink_to(home / ".ssh" / "id_ed25519")
    read_extra = home / ".local" / "share" / "nvim"
    read_extra.mkdir(parents=True)
    for invalid in (
        "relative/path", "/", str(home), str(project), str(home / ".ssh"),
        str(home / ".config" / "gh"), str(home / ".config"),
        str(home / ".local" / "state" / "dotfiles"),
        str(sibling), str(read_dir) + ":ro", str(read_dir) + "\n",
        str(home / "missing"),
    ):
        bad = run(["--read-path", invalid, "--dry-run"])
        assert bad.returncode != 0, (invalid, bad.stdout)
    assert not operations(), operations()

    preview_read = run(["--read-path", str(read_dir), "--dry-run"])
    assert preview_read.returncode == 0 and str(read_dir) in preview_read.stdout, preview_read.stdout
    assert not operations(), operations()

    declined_read = run(["--read-path", str(read_dir)], answers=(Deny(),))
    assert declined_read.returncode == 0 and "Declined read-only host path mounts" in declined_read.stdout, declined_read.stdout
    assert not any(line.startswith("run ") for line in operations()), operations()

    log.write_text("")
    approved_read = run(["--read-path", str(read_dir), "--read-path", str(read_extra),
                         "--read-path", str(read_dir)],
                        answers=(Confirm(), Confirm()))
    assert approved_read.returncode == 0, approved_read.stdout
    launch = next(line for line in operations() if line.startswith("run "))
    read_mounts = [part for part in launch.split()
                   if part.startswith("/tmp/dotfiles-opencode-read-") and part.endswith(":ro,nosuid,nodev,noexec")]
    assert len(read_mounts) == 2, launch
    sources = []
    for index, (mount, original) in enumerate(zip(read_mounts, (read_dir, read_extra))):
        source, dest, flags = mount.split(":")
        assert source.endswith(f"/content/{index}") and source != str(original)
        assert dest == f"/tmp/host-ro{original}" and flags == "ro,nosuid,nodev,noexec"
        sources.append(Path(source))
    assert not sources[0].parent.parent.exists(), "snapshot was not cleaned up"
    assert (read_dir / "init.lua").read_text() == "later host change\n"
    assert launch.count("--volume ") == 5, launch
    assert str(home / ".ssh") not in launch

    # Credential preflight refuses suspicious filenames and token patterns
    # before any confirmation, dry-run summary or Podman operation.
    log.write_text("")
    secret_dir = home / ".config" / "nvim-secrets"
    secret_dir.mkdir(parents=True)
    (secret_dir / "init.lua").write_text('key = "ghp_' + "A" * 36 + '"')
    flagged = run(["--read-path", str(secret_dir), "--dry-run"])
    assert flagged.returncode != 0 and "Gitleaks detected potential credentials" in flagged.stdout, flagged.stdout
    assert "AAAA" not in flagged.stdout and "synthetic finding" not in flagged.stdout, flagged.stdout
    assert not operations(), operations()
    (secret_dir / "init.lua").write_text("-- clean now\n")
    (secret_dir / ".env").write_text("API_KEY=1234567890abcdefghijklmnop\n")
    flagged_name = run(["--read-path", str(secret_dir), "--dry-run"])
    assert flagged_name.returncode != 0 and "credential filename" in flagged_name.stdout, flagged_name.stdout
    assert not operations(), operations()
    (secret_dir / ".env").unlink()
    os.mkfifo(secret_dir / "unscannable")
    incomplete = run(["--read-path", str(secret_dir), "--dry-run"])
    assert incomplete.returncode != 0 and "scan incomplete" in incomplete.stdout.lower(), incomplete.stdout
    assert not operations(), operations()
    (secret_dir / "unscannable").unlink()

    # Large compiled language-server binaries are skipped before the text size cap.
    binary_dir = home / ".local" / "share" / "nvim" / "lsp"
    binary_dir.mkdir(parents=True)
    (binary_dir / "language-server").write_bytes(b"\x7fELF" + b"\0" * (3 * 1024 * 1024))
    binary_ok = run(["--read-path", str(binary_dir), "--dry-run"])
    assert binary_ok.returncode == 0 and "1 binary" in binary_ok.stdout, binary_ok.stdout
    assert not operations(), operations()
    (binary_dir / "mermaid.min.js").write_bytes(b"var x=" + b"a" * (3 * 1024 * 1024))
    asset_ok = run(["--read-path", str(binary_dir), "--dry-run"])
    assert asset_ok.returncode == 0, asset_ok.stdout
    assert not operations(), operations()
    (binary_dir / "huge.txt").write_bytes(b"a" * (17 * 1024 * 1024))
    oversized = run(["--read-path", str(binary_dir), "--dry-run"])
    assert oversized.returncode != 0 and "file too large to scan" in oversized.stdout, oversized.stdout
    assert not operations(), operations()

    # No blanket fixture or generated-text exemptions; scan even these files.
    plugin_dir = home / ".local" / "share" / "nvim" / "lazy" / "nvim-lint"
    for relative in (".github/workflows/tests.yml", "snippets/terraform.json",
                     "spec/key_spec.lua", "node_modules/config.js", "file.min.js"):
        fixture = plugin_dir / relative
        fixture.parent.mkdir(parents=True, exist_ok=True)
        fixture.write_text("ghp_" + "A" * 36)
        flagged = run(["--read-path", str(plugin_dir), "--dry-run"])
        assert flagged.returncode != 0 and "Gitleaks detected" in flagged.stdout, flagged.stdout
        fixture.unlink()
    (plugin_dir / "spec" / ".env").write_text("synthetic")
    flagged = run(["--read-path", str(plugin_dir), "--dry-run"])
    assert flagged.returncode != 0 and "credential filename" in flagged.stdout, flagged.stdout
    (plugin_dir / "spec" / ".env").unlink()
    (plugin_dir / "config").write_text("MOCK_SCANNER_ERROR")
    failed_scan = run(["--read-path", str(plugin_dir), "--dry-run"])
    assert failed_scan.returncode != 0 and "offline network isolation failed" in failed_scan.stdout, failed_scan.stdout
    assert not operations(), operations()
    (plugin_dir / "config").write_text("clean")
    unshare.write_text("#!/usr/bin/env bash\nexit 1\n")
    isolated = run(["--read-path", str(plugin_dir), "--dry-run"])
    assert isolated.returncode != 0 and "offline network isolation failed" in isolated.stdout, isolated.stdout
    assert not operations(), operations()

    # Missing runtime is offered through the reusable mise-backed prerequisite,
    # not an inline apt command or a silent Podman installation.
    podman_template = bin_dir / "podman-template"
    podman.rename(podman_template)
    # Use a deliberately minimal PATH so a CI runner's real Podman cannot
    # hide the missing-runtime branch of the launcher.
    for name in ("bash", "git", "dirname", "cp", "chmod", "stty", "mkdir", "mktemp", "rm", "rmdir"):
        target = shutil.which(name)
        assert target is not None, name
        link = bin_dir / name
        if not link.exists():
            link.symlink_to(target)
    # Use the same interpreter running the tests, not a mise shim.
    (bin_dir / "python3").symlink_to(sys.executable)
    env["PATH"] = str(bin_dir)
    fake_mise = bin_dir / "mise"
    fake_mise.write_text('''#!/usr/bin/env bash
if [[ "$1" == --version ]]; then echo '2026.11.9 fake'; exit 0; fi
printf '%s|%s\n' "$MISE_GLOBAL_CONFIG_FILE" "$*" >> "$MOCK_MISE_LOG"
case "$*" in
  "-C / bootstrap --only packages --dry-run") exit 0 ;;
  "-C / bootstrap --only packages")
    cp "$MOCK_PODMAN_TEMPLATE" "$MOCK_BIN/podman"
    chmod +x "$MOCK_BIN/podman"
    ;;
  *) exit 83 ;;
esac
''')
    fake_mise.chmod(0o755)
    env.update({"MOCK_PODMAN_TEMPLATE": str(podman_template),
                "MOCK_BIN": str(bin_dir), "MOCK_MISE_LOG": str(log)})
    log.write_text("")
    refused_runtime = run(answers=(Deny(),))
    assert refused_runtime.returncode != 0 and "was not installed" in refused_runtime.stdout
    assert not podman.exists()
    assert not any(line.startswith("run ") for line in operations())

    log.write_text("")
    approved_runtime = run(answers=(Confirm(), Confirm()))
    assert approved_runtime.returncode == 0, approved_runtime.stdout
    assert "AGENT_MOCK_LAUNCHED" in approved_runtime.stdout
    assert podman.exists()
    scoped = str(ROOT / "src/modules/podman/mise.toml")
    assert f"{scoped}|-C / bootstrap --only packages --dry-run" in operations(), operations()
    assert f"{scoped}|-C / bootstrap --only packages" in operations(), operations()
    assert any(line.startswith("run ") for line in operations())

    print("PASS: OpenCode rootless scope, dry-run, consent, explicit credentials and repeatability")
