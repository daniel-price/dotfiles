#!/usr/bin/env python3
"""Propose only forward, age-eligible Homebrew recipe changes from official taps."""

import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src/lib"))
from brew_packages import load_pins, recipe_version, version_key


def gh(endpoint):
    return json.loads(subprocess.check_output(["gh", "api", endpoint], text=True))


def recipe_at(pin, cutoff=None):
    query = f"repos/{pin['repo']}/commits?path={pin['path']}&per_page=1"
    if cutoff:
        query += "&until=" + cutoff.strftime("%Y-%m-%dT%H:%M:%SZ")
    commits = gh(query)
    if not commits:
        raise ValueError(f"No reviewed history for {pin['path']}")
    commit = commits[0]
    # gh decodes the official contents API response using its raw media type.
    source = subprocess.check_output(
        ["gh", "api", "-H", "Accept: application/vnd.github.raw+json",
         f"repos/{pin['repo']}/contents/{pin['path']}?ref={commit['sha']}"], text=True)
    if pin["kind"] == "formula":
        # Third-party taps cannot use Homebrew/core bottles. Source and
        # resource checksums remain intact; do not allow HEAD installations.
        source = re.sub(r"^  (?:bottle|head) do\n.*?^  end\n\n", "", source, flags=re.M | re.S)
    date = commit["commit"]["committer"]["date"]
    if cutoff and datetime.fromisoformat(date.replace("Z", "+00:00")) > cutoff:
        raise ValueError("Upstream returned a release newer than the age cutoff")
    return source, commit["sha"], date


def osv(config, version):
    payload = json.dumps({
        "version": version,
        "package": {"ecosystem": config["ecosystem"], "name": config["package"]},
    }).encode()
    request = urllib.request.Request("https://api.osv.dev/v1/query", data=payload,
                                     headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response).get("vulns", [])


def affected_by_range(version, expression):
    # Common GH advisory conjunctions only. Unknown syntax requires review,
    # never an automatic security exception.
    result = True
    for clause in expression.split(","):
        match = re.fullmatch(r"\s*(<=|>=|<|>|=|==)?\s*(\d+\.\d+(?:\.\d+)?)\s*", clause)
        if not match:
            return None
        left, right = version_key(version), version_key(match[2])
        result &= {"<": left < right, "<=": left <= right, ">": left > right,
                   ">=": left >= right, "=": left == right, "==": left == right}[match[1] or "="]
    return result


def osv_evidence(config, current, candidate):
    evidence = []
    identity = f"{config['ecosystem']}/{config['package']}"
    for advisory in osv(config, current):
        if advisory.get("withdrawn"):
            continue
        for affected in advisory.get("affected", []):
            package = affected.get("package", {})
            if (package.get("name"), package.get("ecosystem")) != (config["package"], config["ecosystem"]):
                continue
            for interval in affected.get("ranges", []):
                for event in interval.get("events", []):
                    if "fixed" in event and version_key(candidate) >= version_key(event["fixed"]) > version_key(current):
                        evidence.append(advisory["id"])
        print(f"{identity} advisory to review: {advisory['id']}")
    if evidence:
        still_affected = {item["id"] for item in osv(config, candidate) if not item.get("withdrawn")}
        return sorted(set(evidence) - still_affected)
    return []


def github_evidence(config, current, candidate):
    evidence = []
    repo = config["repo"]
    package_filter = config.get("package_name_contains", "").lower()
    for advisory in gh(f"repos/{repo}/security-advisories?state=published&per_page=100"):
        if advisory.get("withdrawn_at"):
            continue
        for vulnerability in advisory.get("vulnerabilities", []):
            package = ((vulnerability.get("package") or {}).get("name") or "").lower()
            if package_filter and package_filter not in package:
                continue
            expression = vulnerability.get("vulnerable_version_range") or ""
            old_affected = affected_by_range(current, expression)
            new_affected = affected_by_range(candidate, expression)
            if old_affected is False:
                continue
            print(f"{repo} advisory to review: {advisory['ghsa_id']} {advisory['html_url']}")
            patched = vulnerability.get("patched_versions") or ""
            try:
                fixed = version_key(patched)
            except ValueError:
                continue
            if old_affected is True and new_affected is False and version_key(candidate) >= fixed > version_key(current):
                evidence.append(advisory["ghsa_id"])
    return sorted(set(evidence))


SECURITY_CHECKERS = {
    "osv": osv_evidence,
    "github": github_evidence,
}


def security_evidence(config, current, candidate):
    return SECURITY_CHECKERS[config["source"]](config, current, candidate)


def update(root, mode, now):
    pins = load_pins(root)
    for name, pin in pins.items():
        cutoff = now - timedelta(days=7) if mode == "regular" else None
        source, commit, published = recipe_at(pin, cutoff)
        version = recipe_version(name, pin, source)
        digest = hashlib.sha256(source.encode()).hexdigest()
        if version_key(version) < version_key(pin["version"]):
            continue
        if version == pin["version"] and digest != pin["sha256"]:
            raise ValueError(f"{name} changed recipe without a version bump; manual review required")
        evidence = security_evidence(pin["security"], pin["version"], version) if mode == "security" else []
        if version_key(version) <= version_key(pin["version"]):
            continue
        if mode == "security" and not evidence:
            continue
        print(f"{name}: {pin['version']} -> {version}" + (f" ({', '.join(evidence)})" if evidence else ""))
        (root / pin["recipe"]).write_text(source)
        pin.update(version=version, commit=commit, published=published, sha256=digest)
    (root / "pins.json").write_text(json.dumps(pins, indent=2) + "\n")
    load_pins(root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["regular", "security"])
    args = parser.parse_args()
    update(ROOT / "src/homebrew", args.mode, datetime.now(timezone.utc))


if __name__ == "__main__":
    main()
