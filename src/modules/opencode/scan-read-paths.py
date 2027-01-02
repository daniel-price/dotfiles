"""Bounded credential preflight for explicitly approved read-only host paths.

Prints locations and pattern names only; never prints matched secret values.
Fail closed on findings, unreadable files or incomplete scans.
"""

import os
import re
import stat
import sys
from pathlib import Path

MAX_FILE_BYTES = 16 * 1024 * 1024
MAX_FILES = 50000
MAX_BYTES = 256 * 1024 * 1024
MAX_FINDINGS = 20

SKIP_DIR_PARTS = frozenset({"node_modules", "mason"})
BINARY_EXTENSIONS = frozenset({
    ".a", ".class", ".db", ".dll", ".dylib", ".gif", ".ico", ".jar", ".jpg",
    ".jpeg", ".js.map", ".node", ".o", ".pdf", ".png", ".pyc", ".pyd", ".so",
    ".sqlite", ".sqlite3", ".ttf", ".wasm", ".woff", ".woff2", ".zip", ".gz",
    ".tar", ".zst", ".mp3", ".mp4",
})
SUSPICIOUS_NAMES = frozenset({
    ".env", ".git-credentials", ".netrc", "application_default_credentials.json",
    "credentials.json", "id_dsa", "id_ecdsa", "id_ed25519", "id_rsa",
})
SUSPICIOUS_SUFFIXES = (".agekey", ".key", ".p12", ".pfx", ".jks", ".pem")
# Minified web bundles shipped in plugin static assets are generated, not config.
GENERATED_ASSET_SUFFIXES = (".min.js", ".min.css", ".bundle.js", ".js.map", ".css.map")
PLACEHOLDER_WORDS = ("example", "fake", "dummy", "sample", "placeholder", "changeme", "synth", "your")
# Public plugin test fixtures, snippets and CI examples commonly contain
# synthetic secret patterns; skip pattern checks there (not filename checks).
FIXTURE_DIR_PARTS = frozenset({"spec", "test", "tests", "fixtures", "__fixtures__", "snippets", ".github"})
FIXTURE_NAME_PARTS = ("_spec.", ".spec.", ".test.", "fixture", "example")

PATTERNS = (
    ("private key header", re.compile(rb"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")),
    ("age secret key", re.compile(rb"AGE-SECRET-KEY-1[0-9A-Z]{40,}", re.IGNORECASE)),
    ("AWS access key", re.compile(rb"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("GitHub token", re.compile(rb"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})\b")),
    ("OpenAI/Anthropic token", re.compile(rb"\bsk-(?:ant-)?[A-Za-z0-9_-]{32,}\b")),
    ("npm token", re.compile(rb"\bnpm_[A-Za-z0-9]{36,}\b")),
    ("Slack token", re.compile(rb"\bxox[baprs]-[A-Za-z0-9-]{10,}\b")),
    ("URL credentials", re.compile(rb"https?://[^/\s:@]+:(?P<value>[^/\s@]+)@")),
    ("credential assignment", re.compile(
        rb"(?i)\b(?:api[_-]?key|access[_-]?token|auth(?:orization)?[_-]?token|"
        rb"secret[_-]?key|client[_-]?secret|password|passwd|private[_-]?key)\b"
        rb"\s*[:=]\s*[\"']?(?P<value>[A-Za-z0-9_./+=~-]{24,})[\"']?"
    )),
)


class ScanIncomplete(Exception):
    """Raised when a path cannot be fully inspected."""


def suspicious_filename(name):
    lowered = name.lower()
    return (lowered in SUSPICIOUS_NAMES or lowered.startswith(".env.")
            or lowered.endswith(SUSPICIOUS_SUFFIXES))


def is_binary(head):
    """Recognise compiled executables so large LSP binaries do not block scans."""
    return (b"\0" in head or head.startswith(b"\x7fELF")
            or head.startswith((b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe",
                                b"\xfe\xed\xfa\xcf", b"\xcf\xfa\xed\xfe", b"MZ")))


def is_fixture(rel):
    path = Path(rel)
    if set(path.parts[:-1]) & FIXTURE_DIR_PARTS:
        return True
    name = path.name.lower()
    return any(part in name for part in FIXTURE_NAME_PARTS)


def is_placeholder(value):
    lowered = value.lower()
    return (any(word in lowered for word in PLACEHOLDER_WORDS)
            or any(sigil in lowered for sigil in ("${", "{{", "<", ">")))


def line_findings(data, rel):
    if is_fixture(rel):
        return []
    findings = []
    for lineno, line in enumerate(data.splitlines(), 1):
        for label, pattern in PATTERNS:
            match = pattern.search(line)
            if not match:
                continue
            if label in ("credential assignment", "URL credentials"):
                value = match.group("value").decode("utf-8", errors="ignore")
                if label == "credential assignment":
                    if not any(char.isdigit() for char in value) or is_placeholder(value):
                        continue
                elif is_placeholder(value):
                    continue
            findings.append((rel, lineno, label))
    return findings


def scan(root):
    if not root.is_dir():
        raise ScanIncomplete(f"not an existing directory: {root}")
    findings = []
    files = 0
    total = 0

    def visit(directory):
        nonlocal files, total
        for entry in sorted(directory.iterdir(), key=lambda path: os.fsencode(path.name)):
            mode = entry.lstat().st_mode
            if stat.S_ISLNK(mode):
                continue
            rel = entry.relative_to(root).as_posix()
            if stat.S_ISDIR(mode):
                relative_parts = entry.relative_to(root).parts
                if (any(part in SKIP_DIR_PARTS for part in relative_parts)
                        or rel.startswith(".git/objects/") or rel == ".git/objects"):
                    continue
                visit(entry)
            elif stat.S_ISREG(mode):
                name = entry.name.lower()
                if suspicious_filename(name):
                    findings.append((rel, 0, "credential filename"))
                if (any(name.endswith(suffix) for suffix in BINARY_EXTENSIONS)
                        or any(name.endswith(suffix) for suffix in GENERATED_ASSET_SUFFIXES)):
                    continue
                try:
                    with entry.open("rb") as stream:
                        head = stream.read(8192)
                        if is_binary(head):
                            continue
                        size = entry.stat().st_size
                        if size > MAX_FILE_BYTES:
                            raise ScanIncomplete(f"file too large to scan ({size} bytes): {root / rel}")
                        files += 1
                        total += size
                        if files > MAX_FILES or total > MAX_BYTES:
                            raise ScanIncomplete(f"scan limit exceeded under {root}; narrow --read-path")
                        data = head + stream.read()
                except OSError as error:
                    raise ScanIncomplete(f"unreadable file: {root / rel} ({error.strerror})") from error
                findings.extend(line_findings(data, rel))
            else:
                raise ScanIncomplete(f"unsupported filesystem entry: {root / rel}")

    visit(root)
    return findings


def main(paths):
    all_findings = []
    for raw in paths:
        root = Path(raw)
        try:
            all_findings.extend(scan(root))
        except (OSError, ScanIncomplete) as error:
            print(f"Credential scan incomplete: {error}", file=sys.stderr)
            return 1
    if all_findings:
        print(f"Potential credential material found in {len(all_findings)} location(s):", file=sys.stderr)
        for rel, lineno, label in all_findings[:MAX_FINDINGS]:
            location = f"{rel}:{lineno}" if lineno else rel
            print(f"  {location} ({label})", file=sys.stderr)
        if len(all_findings) > MAX_FINDINGS:
            print(f"  ... {len(all_findings) - MAX_FINDINGS} more", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
