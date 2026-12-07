#!/usr/bin/env bash
# Exercise the real image on CI without credentials or an LLM request.
set -euo pipefail

ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

# shellcheck source=src/modules/opencode/image-versions.sh
source "$ROOT/src/modules/opencode/image-versions.sh"

main() {
    # EXIT trap runs after main returns; keep cleanup paths in script scope.
    scratch=$(mktemp -d)
    image="dotfiles-opencode-smoke:$$"
    trap 'docker image rm "$image" >/dev/null 2>&1 || :; rm -rf "$scratch"' EXIT
    mkdir -p "$scratch/workspace" "$scratch/data" "$scratch/dev"
    cat >"$scratch/workspace/mise.toml" <<'TOML'
[tools]
node = "22.16.0"
[tasks.test]
run = "node --version"
TOML
    docker build --build-arg "MISE_IMAGE=$MISE_IMAGE" --build-arg "OPENCODE_VERSION=$OPENCODE_VERSION" \
        --file "$ROOT/src/modules/opencode/Containerfile" \
        --tag "$image" "$ROOT/src/modules/opencode"
    local -a args=(
        run --rm --read-only --tmpfs "/tmp:rw,exec,mode=1777"
        --user "$(id -u):$(id -g)"
        --env HOME=/tmp --env XDG_CONFIG_HOME=/tmp/.config
        --env XDG_DATA_HOME=/opencode-data --env XDG_CACHE_HOME=/opencode-dev/cache
        --volume "$scratch/workspace:/workspace:rw"
        --volume "$scratch/data:/opencode-data:rw"
        --volume "$scratch/dev:/opencode-dev:rw"
        --workdir /workspace
    )
    if docker "${args[@]}" "$image" --version; then
        printf '%s\n' 'Unapproved startup should fail.' >&2
        return 1
    fi
    args+=(--env MISE_TRUSTED_CONFIG_PATHS=/workspace)
    docker "${args[@]}" "$image" --version
    docker "${args[@]}" --entrypoint mise "$image" run test
    # The second container must resolve the cached runtime without networking.
    docker "${args[@]}" --network none --entrypoint mise "$image" exec -- node --version
}

main "$@"
