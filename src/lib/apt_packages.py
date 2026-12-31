#!/usr/bin/env python3
"""Prepare a private package-only mise config without downgrading installed APT packages."""

import argparse
import json
import os
import re
import subprocess
import sys
import tomllib
from pathlib import Path

CODENAME = "noble"
ARCHITECTURE = "amd64"
PACKAGE = re.compile(r"[a-z0-9][a-z0-9+.-]+")
VERSION = re.compile(r"(?:[0-9]+:)?[0-9][0-9A-Za-z.+~:\-]*")


def read_bootstrap(path):
    with path.open("rb") as stream:
        return tomllib.load(stream)["bootstrap"]


def apt_pins(bootstrap):
    pins = {}
    for key, entry in bootstrap["packages"].items():
        if not key.startswith("apt:"):
            continue
        name = key.removeprefix("apt:")
        version = entry.get("version") if isinstance(entry, dict) else None
        if not PACKAGE.fullmatch(name) or not isinstance(version, str) or not VERSION.fullmatch(version):
            raise ValueError(f"APT package {key} requires an exact reviewed version")
        if entry != {"os": "linux", "version": version}:
            raise ValueError(f"Unsupported APT declaration: {key}")
        pins[name] = version
    if not pins:
        raise ValueError("No reviewed APT package pins")
    return pins


def read_codename(path):
    fields = {}
    for line in path.read_text().splitlines():
        key, _, value = line.partition("=")
        if key in {"UBUNTU_CODENAME", "VERSION_CODENAME"}:
            fields[key] = value.strip('"' + "'")
    return fields.get("UBUNTU_CODENAME") or fields.get("VERSION_CODENAME")


def installed_version(name):
    result = subprocess.run(
        ["dpkg-query", "-W", "-f=${db:Status-Abbrev}\\t${Version}\\n", name],
        capture_output=True, text=True, env=dict(os.environ, LC_ALL="C"),
    )
    if result.returncode == 1 and not result.stdout and "no packages found matching" in result.stderr:
        return None
    result.check_returncode()
    status, version = result.stdout.rstrip("\n").split("\t")
    if len(status) != 3 or status[2] != " ":
        raise ValueError(f"Unexpected dpkg status for {name}: {status!r}")
    if status[1] != "i":
        return None
    if not VERSION.fullmatch(version):
        raise ValueError(f"Unexpected installed version for {name}: {version!r}")
    return version


def version_ge(left, right):
    result = subprocess.run(["dpkg", "--compare-versions", left, "ge", right], check=False)
    if result.returncode not in (0, 1):
        raise ValueError(f"Could not compare Debian versions {left!r}, {right!r}")
    return result.returncode == 0


def inline(value):
    """Serialize the supported package/source TOML values, not arbitrary config."""
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, list):
        return "[" + ", ".join(map(inline, value)) + "]"
    if isinstance(value, dict):
        return "{ " + ", ".join(f"{inline(key)} = {inline(item)}" for key, item in value.items()) + " }"
    raise ValueError(f"Unsupported package config value: {value!r}")


def effective_config(bootstrap, lookup=installed_version, compare=version_ge):
    pins = apt_pins(bootstrap)
    if set(bootstrap) - {"packages", "apt"} or set(bootstrap.get("apt", {})) - {"sources"}:
        raise ValueError("Review new bootstrap configuration before generating the APT package plan")
    packages = dict(bootstrap["packages"])
    for name, pin in pins.items():
        installed = lookup(name)
        if installed is not None and compare(installed, pin):
            # Keep the entry visible to mise, but require the version actually
            # installed; even a PPA source migration cannot lower an exact pin.
            packages[f"apt:{name}"] = {"os": "linux", "version": installed}
            if installed != pin:
                print(f"Keeping {name} {installed} (newer than reviewed {pin})", file=sys.stderr)
    sources = bootstrap.get("apt", {}).get("sources", {})
    return "\n".join([
        "# Generated for this package transaction; never persist.",
        "[bootstrap.apt.sources]",
        *(f"{inline(name)} = {inline(entry)}" for name, entry in sources.items()),
        "",
        "[bootstrap.packages]",
        *(f"{inline(name)} = {inline(entry)}" for name, entry in packages.items()),
        "",
        "[settings]",
        "auto_install = false",
        "",
    ])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--os-release", type=Path, default=Path("/etc/os-release"))
    args = parser.parse_args()
    try:
        codename = read_codename(args.os_release)
        arch = subprocess.check_output(["dpkg", "--print-architecture"], text=True).strip()
        if (codename, arch) != (CODENAME, ARCHITECTURE):
            raise ValueError(
                f"No reviewed APT pins for {codename or 'unknown'}/{arch}; "
                f"only {CODENAME}/{ARCHITECTURE} is currently supported"
            )
        print(effective_config(read_bootstrap(args.manifest)), end="")
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"APT package plan: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
