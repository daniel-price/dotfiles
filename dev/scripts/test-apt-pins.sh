#!/usr/bin/env bash
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

main() (
    local mirror=${1:-}
    case "$mirror" in
    ubuntu | pop) ;;
    *)
        printf 'Usage: %s ubuntu|pop\n' "$0" >&2
        return 2
        ;;
    esac
    # Run only inside a disposable Ubuntu 24.04 container. The checkout must be
    # mounted read-only and neither credentials nor the Docker socket exposed.
    [[ -f /.dockerenv ]] || {
        printf '%s\n' 'APT pin installation tests require a disposable container.' >&2
        return 1
    }
    # shellcheck disable=SC1091
    source /etc/os-release
    [[ "$ID" == ubuntu && "$VERSION_CODENAME" == noble && "$(dpkg --print-architecture)" == amd64 ]] || {
        printf '%s\n' 'Expected Ubuntu 24.04 amd64 test container.' >&2
        return 1
    }
    export DEBIAN_FRONTEND=noninteractive
    if [[ "$mirror" == pop ]]; then
        # Only change the disposable mirror, never a user's host configuration.
        sed -i -E 's#^URIs: https?://(archive|security)\.ubuntu\.com/ubuntu/?$#URIs: http://apt.pop-os.org/ubuntu#' /etc/apt/sources.list.d/ubuntu.sources
        [[ "$(grep -c '^URIs: http://apt.pop-os.org/ubuntu$' /etc/apt/sources.list.d/ubuntu.sources)" == 2 ]]
    fi
    local scratch package_data
    scratch=$(mktemp -d)
    trap 'rm -rf -- "$scratch"' EXIT
    package_data=$(
        PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT" "$scratch/mise.toml" <<'PYTHON'
import sys
from pathlib import Path
root = Path(sys.argv[1])
sys.path.insert(0, str(root / "src/lib"))
from apt_packages import apt_pins, inline, read_bootstrap
config = read_bootstrap(root / "src/mise.toml")
pins = apt_pins(config)
sources = config.get("apt", {}).get("sources", {})
Path(sys.argv[2]).write_text("\n".join([
    "[bootstrap.apt.sources]",
    *(f"{inline(name)} = {inline(entry)}" for name, entry in sources.items()),
    "",
    "[bootstrap.packages]",
    *(f"{inline('apt:' + name)} = {inline(version)}" for name, version in pins.items()),
    "",
]))
for name, version in pins.items():
    print(f"{name}={version}")
PYTHON
    ) || return 1
    local -a specs=()
    local item
    while IFS= read -r item; do
        specs+=("$item")
    done <<<"$package_data"
    apt-get update -o APT::Update::Error-Mode=any
    # Exercise the same native mise pin syntax used at runtime. The temporary
    # manifest contains no tools, dotfiles, or non-APT packages.
    MISE_GLOBAL_CONFIG_FILE="$scratch/mise.toml" mise -C / bootstrap packages apply --yes
    MISE_GLOBAL_CONFIG_FILE="$scratch/mise.toml" mise -C / bootstrap packages status --missing
    for item in "${specs[@]}"; do
        [[ "$(dpkg-query -W -f='${Version}' "${item%%=*}")" == "${item#*=}" ]] || {
            printf 'Wrong installed version for %s\n' "$item" >&2
            return 1
        }
    done
)

main "$@"
