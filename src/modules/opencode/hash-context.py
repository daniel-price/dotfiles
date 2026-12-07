"""Hash a local container build context without platform-specific tar options."""

import hashlib
import os
import stat
import sys
from pathlib import Path


def context_hash(context, parent_image):
    digest = hashlib.sha256()

    def field(value):
        digest.update(os.fsencode(value) + b"\0")

    def walk(directory):
        for path in sorted(directory.iterdir(), key=lambda p: os.fsencode(p.name)):
            mode = path.lstat().st_mode
            field(str(path.relative_to(context)))
            field(str(mode))
            if stat.S_ISLNK(mode):
                field(os.readlink(path))
            elif stat.S_ISDIR(mode):
                walk(path)
            elif stat.S_ISREG(mode):
                contents = hashlib.sha256()
                with path.open("rb") as stream:
                    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                        contents.update(chunk)
                field(contents.hexdigest())
            else:
                raise ValueError(f"Unsupported build context entry: {path}")

    field(parent_image)
    walk(context)
    return digest.hexdigest()


if __name__ == "__main__":
    print(context_hash(Path(sys.argv[1]), sys.argv[2]))
