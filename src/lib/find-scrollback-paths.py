"""Extract readable file paths from terminal text, newest first.

Only path-shaped tokens are considered; bare words are intentionally ignored.
Quoted paths and backslash-escaped spaces are supported. Relative paths are
interpreted in the caller's current directory, not a historical working directory.
"""

import os
from pathlib import Path
import re
import sys

TOKENS = re.compile(r'''"([^"]+)"|'([^']+)'|((?:\\ |[^\s"'<>|])+)''')


def find_paths(lines):
    seen = set()
    for line in reversed(lines):
        for match in reversed(list(TOKENS.finditer(line))):
            quoted = match.group(1) or match.group(2)
            token = quoted if quoted is not None else match.group(3).replace(r"\ ", " ")
            if quoted is None:
                token = token.lstrip("([{")
            if "/" not in token or "://" in token or token.startswith("//"):
                continue
            # Try the literal token first, then common diagnostic punctuation.
            options = [token]
            if quoted is None:
                trimmed = token.rstrip(".,;:)]}")
                options.extend([trimmed, re.sub(r":\d+(?::\d+)?$", "", trimmed)])
            for option in options:
                if not option or "\n" in option or "\0" in option:
                    continue
                path = Path(os.path.abspath(os.path.expanduser(option)))
                try:
                    readable = path.is_file() and os.access(path, os.R_OK)
                except (OSError, ValueError):
                    continue
                if readable:
                    if path not in seen:
                        seen.add(path)
                        yield str(path)
                    break


if __name__ == "__main__":
    for candidate in find_paths(sys.stdin.read().splitlines()):
        print(candidate)
