#!/usr/bin/env python3
"""The standalone reset recognises stale links without requiring mise or a checkout."""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "src/bin/,dotfiles"

with tempfile.TemporaryDirectory(prefix="dotfiles-reset-") as scratch:
    home = Path(scratch).resolve()
    config = home / ".config"
    (config / "git").mkdir(parents=True)
    (config / "zellij/layouts").mkdir(parents=True)
    old = home / ".dotfiles"
    (home / ".zshrc").symlink_to(old / "scripts/setup/../../.config/zsh/zshrc")
    (config / "git/config").write_text("# unrelated")
    (config / "zellij/config.kdl").symlink_to(home / "foreign")
    layout = config / "zellij/layouts/default.kdl"
    layout.symlink_to(old / "src/home/.config/zellij/layouts/default.kdl")
    env = {**os.environ, "HOME": str(home), "XDG_CONFIG_HOME": str(config),
           "XDG_DATA_HOME": str(home / ".local/share"), "XDG_CACHE_HOME": str(home / ".cache"),
           "XDG_STATE_HOME": str(home / ".local/state"), "PATH": "/usr/bin:/bin"}
    for name in ("work", "unrelated"):
        profile = config / "mise/conf.d" / name
        subprocess.run(["git", "init", "-q", str(profile)], env=env, check=True)
        subprocess.run(["git", "-C", str(profile), "remote", "add", "origin",
                        "https://github.com/example/.dotfiles-profile-work.git"], env=env, check=True)
        (config / name).symlink_to(profile / "settings")
    module_link = config / "mise/config.sample-tool.toml"
    module_link.symlink_to(old / "src/modules/sample-tool/config.sample-tool.toml")
    foreign_link = config / "mise/config.other.toml"
    foreign_link.symlink_to(home / "other/config.other.toml")
    preview = subprocess.run(["bash", str(SCRIPT), "cleanup"], env=env, text=True,
                             capture_output=True, check=True)
    assert "Remove managed link" in preview.stdout, preview
    assert str(layout) in preview.stdout, preview
    assert "Remove profile-managed link " + str(config / "work") in preview.stdout, preview
    assert "Remove profile-managed link " + str(config / "unrelated") not in preview.stdout
    assert (config / "work").is_symlink()
    assert f"Remove managed link {module_link}" in preview.stdout
    assert f"Remove managed link {foreign_link}" not in preview.stdout
    assert layout.is_symlink()
    assert "Existing non-symlink" in preview.stderr, preview
    assert "Unrelated symlink" in preview.stderr, preview
    assert (home / ".zshrc").is_symlink()
    assert (config / "git/config").read_text() == "# unrelated"
    refused = subprocess.run(["bash", str(SCRIPT), "cleanup", "--apply"], env=env,
                             stdin=subprocess.DEVNULL, capture_output=True)
    assert refused.returncode != 0
    assert (home / ".zshrc").is_symlink()

print("PASS: standalone reset previews stale links and refuses noninteractive apply")
