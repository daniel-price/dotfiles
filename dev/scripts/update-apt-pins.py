#!/usr/bin/env python3
"""Update Base APT pins using Launchpad binary publication dates and Debian version order."""

import argparse
import datetime as dt
import json
import sys
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src/lib"))
from apt_packages import ARCHITECTURE, CODENAME, VERSION, apt_pins, read_bootstrap, version_ge  # noqa: E402

API = "https://api.launchpad.net/1.0"
UBUNTU = API + "/ubuntu/+archive/primary"
RELEASE_AGE = dt.timedelta(days=7)
POCKETS = {"Release", "Updates", "Security"}


def archive_for(name, sources):
    source = sources.get(name)
    if source is None:
        return UBUNTU
    if not isinstance(source, dict) or "ppa" not in source:
        raise ValueError(f"No publication-age provider configured for {name}")
    owner, archive = source["ppa"].removeprefix("ppa:").split("/")
    return f"{API}/~{owner}/+archive/ubuntu/{archive}"


def publications(name, archive):
    """Only consider currently published binaries for our reviewed target."""
    query = urllib.parse.urlencode({
        "ws.op": "getPublishedBinaries", "binary_name": name, "exact_match": "true",
        "distro_arch_series": f"{API}/ubuntu/{CODENAME}/{ARCHITECTURE}",
        "status": "Published", "ws.size": 100,
    })
    url = f"{archive}?{query}"
    pages = 0
    while url:
        # Stay on the same archive endpoint when following pagination.
        if urllib.parse.urlsplit(url)._replace(query="", fragment="").geturl() != archive:
            raise ValueError("Unexpected Launchpad pagination URL")
        pages += 1
        if pages > 20:
            raise ValueError(f"Too many publication pages for {name}")
        request = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": "dotfiles-apt-pins"})
        with urllib.request.urlopen(request, timeout=30) as response:
            data = json.load(response)
        for entry in data["entries"]:
            if entry["binary_package_name"] != name or entry["status"] != "Published":
                raise ValueError(f"Unexpected publication record for {name}")
            yield entry
        url = data.get("next_collection_link")


def select_version(current, entries, *, official, security_only, now):
    chosen = current
    for entry in entries:
        version = entry["binary_package_version"]
        pocket = entry["pocket"]
        if not VERSION.fullmatch(version) or pocket not in (POCKETS if official else {"Release"}):
            continue
        # Never exempt third-party publications based on an arbitrary pocket label.
        security = official and pocket == "Security"
        published = entry.get("date_published")
        if published is None:
            continue
        date = dt.datetime.fromisoformat(published)
        if date.tzinfo is None or date > now:
            raise ValueError(f"Invalid publication date: {published}")
        if not security and (security_only or date > now - RELEASE_AGE):
            continue
        if version != chosen and version_ge(version, chosen):
            chosen = version
    return chosen


def replace_pin(text, name, current, new):
    """Preserve reviewed TOML layout and fail if it was edited unexpectedly."""
    old = f'"apt:{name}" = {{ os = "linux", version = "{current}" }}'
    replacement = f'"apt:{name}" = {{ os = "linux", version = "{new}" }}'
    if text.count(old) != 1:
        raise ValueError(f"Cannot locate exact reviewed APT declaration for {name}")
    return text.replace(old, replacement)


def proposed_changes(manifest, *, security_only, now, fetch=publications):
    bootstrap = read_bootstrap(manifest)
    sources = bootstrap.get("apt", {}).get("sources", {})
    pins = apt_pins(bootstrap)
    if set(sources) - set(pins):
        raise ValueError("Review the publication provider for the newly declared APT source")
    changes = {}
    for name, current in pins.items():
        archive = archive_for(name, sources)
        if security_only and archive != UBUNTU:
            continue
        entries = list(fetch(name, archive))
        if not entries:
            raise ValueError(f"No published packages reported for {name}")
        selected = select_version(current, entries, official=archive == UBUNTU,
                                  security_only=security_only, now=now)
        if selected != current:
            changes[name] = (current, selected)
        elif current not in {entry["binary_package_version"] for entry in entries}:
            print(f"WARNING: reviewed {name}={current} is no longer published; "
                  "no eligible replacement yet", file=sys.stderr)
    return changes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--security-only", action="store_true")
    parser.add_argument("--manifest", type=Path, default=ROOT / "src/mise.toml")
    args = parser.parse_args()
    try:
        changes = proposed_changes(args.manifest, security_only=args.security_only,
                                   now=dt.datetime.now(dt.timezone.utc))
        text = args.manifest.read_text()
        for name, (current, selected) in changes.items():
            text = replace_pin(text, name, current, selected)
            print(f"{name}: {current} -> {selected}")
        if changes:
            args.manifest.write_text(text)
        else:
            print("No eligible APT pin updates")
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f"APT pin review failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
