"""Create bounded, private text snapshots and scan them using offline Gitleaks."""
import os
import shutil
import stat
import subprocess
import sys
from pathlib import Path

MAX_FILE_BYTES = 16 * 1024 * 1024
MAX_ENTRIES = 50000
MAX_BYTES = 256 * 1024 * 1024
SENSITIVE_NAMES = frozenset({
    ".env", ".git-credentials", ".netrc", "application_default_credentials.json",
    "credentials.json", "id_dsa", "id_ecdsa", "id_ed25519", "id_rsa",
    ".ssh", ".gnupg", ".aws", ".kube", ".npmrc", ".pypirc", ".docker",
})
SENSITIVE_SUFFIXES = (".agekey", ".key", ".p12", ".pfx", ".jks", ".pem")
DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
FILE_FLAGS = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK


class Refused(Exception):
    """A snapshot cannot be safely prepared."""


def sensitive(name):
    name = name.lower()
    return (name in SENSITIVE_NAMES or name.startswith(".env.")
            or name.endswith(SENSITIVE_SUFFIXES))


def open_directory(path):
    # Resolve every component without following links, even if an ancestor
    # is replaced after the launcher's initial canonical-path validation.
    fd = os.open("/", DIR_FLAGS)
    try:
        for part in Path(path).parts[1:]:
            child = os.open(part, DIR_FLAGS, dir_fd=fd)
            os.close(fd)
            fd = child
        return fd
    except BaseException:
        os.close(fd)
        raise


class Snapshot:
    def __init__(self):
        self.entries = self.total = self.omitted = 0

    def copy(self, fd, destination):
        destination.mkdir(mode=0o700)
        with os.scandir(fd) as entries:
            for entry in entries:
                self.entries += 1
                if self.entries > MAX_ENTRIES:
                    raise Refused("snapshot entry limit exceeded; narrow --read-path")
                if sensitive(entry.name):
                    raise Refused("credential filename; narrow --read-path")
                mode = entry.stat(follow_symlinks=False).st_mode
                if stat.S_ISLNK(mode) or entry.name == ".git":
                    self.omitted += 1
                    continue
                target = destination / entry.name
                if stat.S_ISDIR(mode):
                    child = os.open(entry.name, DIR_FLAGS, dir_fd=fd)
                    try:
                        self.copy(child, target)
                    finally:
                        os.close(child)
                elif stat.S_ISREG(mode):
                    self.copy_file(fd, entry.name, target)
                else:
                    raise Refused("unsupported filesystem entry; narrow --read-path")

    def copy_file(self, fd, name, target):
        source = os.open(name, FILE_FLAGS, dir_fd=fd)
        with os.fdopen(source, "rb") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode):
                raise Refused("file changed during snapshot")
            head = stream.read(8192)
            if b"\0" in head or head.startswith(b"\x7fELF"):
                self.omitted += 1
                return
            if info.st_size > MAX_FILE_BYTES:
                raise Refused("file too large to scan; narrow --read-path")
            data = head + stream.read(MAX_FILE_BYTES + 1 - len(head))
            if len(data) > MAX_FILE_BYTES:
                raise Refused("file too large to scan; narrow --read-path")
            # Do not expose unsupported binary formats or archives. Do not
            # skip text merely because of its extension or directory name.
            try:
                data.decode("utf-8")
            except UnicodeDecodeError:
                self.omitted += 1
                return
            if b"\0" in data:
                self.omitted += 1
                return
            self.total += len(data)
            if self.total > MAX_BYTES:
                raise Refused("snapshot byte limit exceeded; narrow --read-path")
            with target.open("xb") as output:
                output.write(data)


def scan(root):
    gitleaks = shutil.which("gitleaks")
    unshare = shutil.which("unshare")
    if not gitleaks or not unshare:
        raise Refused("Gitleaks or unshare missing; apply the reviewed dotfiles bootstrap")
    config = root / "gitleaks.toml"
    config.write_text("[extend]\nuseDefault = true\n")
    ignore = root / "gitleaks.ignore"
    ignore.touch()
    # Never use the inspected directory's config, ignore file or inline
    # allow comments. No inherited credential environment or network.
    env = {key: os.environ[key] for key in ("PATH", "HOME") if key in os.environ}
    result = subprocess.run([
        unshare, "--user", "--map-current-user", "--net", "--",
        gitleaks, "dir", "--config", str(config), "--gitleaks-ignore-path", str(ignore),
        "--ignore-gitleaks-allow", "--redact=100", "--no-banner",
        "--max-decode-depth=2", "--exit-code=42", "--timeout=90", str(root / "content"),
    ], cwd=root, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        timeout=100, check=False)
    if result.returncode == 42:
        raise Refused("Gitleaks detected potential credentials; narrow --read-path")
    if result.returncode:
        raise Refused("Gitleaks or offline network isolation failed; no mount approved")


def main(root, paths):
    os.umask(0o077)
    snapshot = Snapshot()
    try:
        (root / "content").mkdir(mode=0o700)
        for index, path in enumerate(paths):
            if sensitive(Path(path).name):
                raise Refused("credential directory")
            fd = open_directory(path)
            try:
                snapshot.copy(fd, root / "content" / str(index))
            finally:
                os.close(fd)
        scan(root)
    except (OSError, Refused, subprocess.TimeoutExpired, RecursionError) as error:
        # OS errors can include paths or uncontrolled text. Do not print
        # scanner output or exception values from subprocesses.
        detail = str(error) if isinstance(error, Refused) else type(error).__name__
        print(f"Credential scan incomplete or refused: {detail}", file=sys.stderr)
        return 1
    print(f"Scanned text snapshot: {snapshot.entries} entries; "
          f"{snapshot.omitted} binary, symlink or Git metadata entries omitted.")
    return 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), sys.argv[2:]))
