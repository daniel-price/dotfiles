#!/usr/bin/env bats

setup() {
    source "$BATS_TEST_DIRNAME/../../../src/lib/commands/environments"
    rc="$BATS_TEST_TMPDIR/miserc.local.toml"
    # Credential tests exercise a mocked gh, not the host installation.
    gh() { return 1; }
}

@test "read selection without creating a file" {
    run edit_environment "$rc" read
    [ "$status" -eq 0 ]
    [ "$output" = '[]' ]
    [ ! -e "$rc" ]
}

@test "remove only the specified profile and preserve comments and other environments" {
    printf '%s\n' '# local selection' 'env = ["opencode","personal","personal-other"] # keep' >"$rc"
    edit_environment "$rc" remove personal
    [ "$(edit_environment "$rc" read)" = '["opencode","personal-other"]' ]
    grep -Fxq '# local selection' "$rc"
    grep -Fq '# keep' "$rc"
}

@test "remove the last profile and re-enable it" {
    edit_environment "$rc" add personal
    enabled_profile "$(edit_environment "$rc" read)" personal
    edit_environment "$rc" remove personal
    [ "$(edit_environment "$rc" read)" = '[]' ]
    edit_environment "$rc" add personal
    [ "$(edit_environment "$rc" read)" = '["personal"]' ]
}

@test "only symlink targets owned by the exact profile are selected" {
    run profile_symlink_targets /profile/mise.personal.toml <<'JSON'
{"files":[
    {"target":"~/.gitconfig","mode":"symlink","origin":{"config":"/profile/mise.personal.toml"}},
    {"target":"~/.config/example","mode":"symlink-each","origin":{"config":"/profile/mise.personal.toml"}},
    {"target":"~/.copy","mode":"copy","origin":{"config":"/profile/mise.personal.toml"}},
    {"target":"~/.zshrc","mode":"symlink","origin":{"config":"/base/mise.toml"}}
]}
JSON
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf '%s\n' '~/.gitconfig' '~/.config/example')" ]
}

@test "invalid removal status fails closed" {
    run profile_symlink_targets /profile/mise.personal.toml <<<'{}'
    [ "$status" -ne 0 ]
}

@test "credential setup works with the Base symlink and keeps identity separate" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    export HOME="$BATS_TEST_TMPDIR/home" GIT_CONFIG_NOSYSTEM=1
    unset GIT_CONFIG_GLOBAL
    mkdir -p "$HOME" "$XDG_CONFIG_HOME/git" "$BATS_TEST_TMPDIR/base"
    cp "$BATS_TEST_DIRNAME/../../../src/home/.config/git/config" "$BATS_TEST_TMPDIR/base/config"
    ln -s "$BATS_TEST_TMPDIR/base/config" "$XDG_CONFIG_HOME/git/config"
    printf '[user]\n    name = Test User\n' >"$HOME/.gitconfig"
    confirm() { return 0; }
    run_step() {
        [ "$1" = '--sensitive' ] || return 1
        shift 2
        [ "$*" = "env GIT_CONFIG_GLOBAL=$XDG_CONFIG_HOME/git/local.conf gh auth setup-git --hostname github.com" ] || return 1
        git config --file "$XDG_CONFIG_HOME/git/local.conf" credential.https://github.com.helper test-helper
    }
    configure_github_credentials
    [ -f "$XDG_CONFIG_HOME/git/local.conf" ]
    [ -L "$XDG_CONFIG_HOME/git/config" ]
    cmp "$BATS_TEST_DIRNAME/../../../src/home/.config/git/config" "$BATS_TEST_TMPDIR/base/config"
    # Read the effective config outside the repository: --global selects only ~/.gitconfig when present.
    [ "$(git -C "$HOME" config --includes --get credential.https://github.com.helper)" = test-helper ]
    [ "$(git -C "$HOME" config --includes --get user.name)" = "Test User" ]
    ! git config --file "$HOME/.gitconfig" --get credential.https://github.com.helper
}

@test "declined credential setup does not create a config directory" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    unset GIT_CONFIG_GLOBAL
    confirm() { return 1; }
    configure_github_credentials
    [ ! -e "$XDG_CONFIG_HOME/git" ]
}

@test "credential setup refuses a symlinked local config" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    unset GIT_CONFIG_GLOBAL
    mkdir -p "$XDG_CONFIG_HOME/git"
    touch "$BATS_TEST_TMPDIR/identity"
    ln -s "$BATS_TEST_TMPDIR/identity" "$XDG_CONFIG_HOME/git/local.conf"
    confirm() { touch "$BATS_TEST_TMPDIR/prompted"; return 0; }
    configure_github_credentials
    [ ! -e "$BATS_TEST_TMPDIR/prompted" ]
    [ ! -s "$BATS_TEST_TMPDIR/identity" ]
}

@test "already configured GitHub helper does not prompt or rewrite config" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    unset GIT_CONFIG_GLOBAL
    mkdir -p "$XDG_CONFIG_HOME/git"
    local config="$XDG_CONFIG_HOME/git/local.conf"
    git config --file "$config" --add credential.https://github.com.helper ''
    git config --file "$config" --add credential.https://github.com.helper '!gh auth git-credential'
    cp "$config" "$BATS_TEST_TMPDIR/original"
    confirm() { touch "$BATS_TEST_TMPDIR/prompted"; return 0; }
    run_step() { return 1; }
    configure_github_credentials
    [ ! -e "$BATS_TEST_TMPDIR/prompted" ]
    cmp "$config" "$BATS_TEST_TMPDIR/original"
}

@test "a different GitHub helper still prompts before replacement" {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
    unset GIT_CONFIG_GLOBAL
    mkdir -p "$XDG_CONFIG_HOME/git"
    git config --file "$XDG_CONFIG_HOME/git/local.conf" credential.https://github.com.helper store
    confirm() { touch "$BATS_TEST_TMPDIR/prompted"; return 1; }
    configure_github_credentials
    [ -e "$BATS_TEST_TMPDIR/prompted" ]
    [ "$(git config --file "$XDG_CONFIG_HOME/git/local.conf" --get credential.https://github.com.helper)" = store ]
}

@test "unchanged profile skips update confirmation" {
    local target="$BATS_TEST_TMPDIR/profile"
    mkdir -p "$target"
    git() {
        case "$3" in
        symbolic-ref) printf 'main\n' ;;
        rev-parse) printf 'same-commit\n' ;;
        merge-base) return 0 ;;
        *) return 1 ;;
        esac
    }
    run_step() { [ "$6" = fetch ]; }
    confirm() { touch "$BATS_TEST_TMPDIR/prompted"; return 1; }
    run update_profile "$target" personal
    [ "$status" -eq 1 ]
    [[ "$output" == *"is up to date"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/prompted" ]
}

@test "already enabled unchanged global profile requires no further approval" {
    local target="$BATS_TEST_TMPDIR/profile"
    local changed=false pending=false
    mkdir -p "$target"
    touch "$target/mise.personal.toml"
    validate_checkout() { return 0; }
    update_profile() { return 1; }
    confirm() { touch "$BATS_TEST_TMPDIR/prompted"; return 1; }
    edit_environment "$rc" add personal
    mise() { touch "$BATS_TEST_TMPDIR/mise-called"; return 1; }
    reconcile_selected_profile owner/.dotfiles-profile-personal personal "$target" "$target/mise.personal.toml" "$rc"
    [ "$changed" = false ]
    [ "$pending" = false ]
    [ ! -e "$BATS_TEST_TMPDIR/prompted" ]
    [ ! -e "$BATS_TEST_TMPDIR/mise-called" ]
}

@test "enabling existing global profile still requires explicit consent" {
    local target="$BATS_TEST_TMPDIR/profile"
    local changed=false pending=false
    mkdir -p "$target"
    touch "$target/mise.personal.toml"
    validate_checkout() { return 0; }
    update_profile() { return 1; }
    confirm() { printf '%s\n' "$1" >>"$BATS_TEST_TMPDIR/prompts"; return 1; }
    run_step() { return 1; }
    reconcile_selected_profile owner/.dotfiles-profile-personal personal "$target" "$target/mise.personal.toml" "$rc"
    [ "$changed" = false ]
    [ "$pending" = true ]
    [ ! -e "$rc" ]
    [[ "$(cat "$BATS_TEST_TMPDIR/prompts")" == "Add personal to "* ]]
    [ "$(wc -l <"$BATS_TEST_TMPDIR/prompts" | tr -d ' ')" = 1 ]
}

@test "no-op previews do not prompt or apply anything" {
    DOTFILES_LOG_FILE="$BATS_TEST_TMPDIR/log"
    DOTFILES_VERBOSE=false
    local changed=false pending=false
    mise() {
        case "$*" in
        '-C / bootstrap packages status --missing') return 0 ;;
        '-C / install --dry-run') printf 'mise all tools are installed\n' >&2 ;;
        '-C / dot apply --dry-run') printf 'mise files: all files are applied\n' >&2 ;;
        *) return 1 ;;
        esac
    }
    confirm() { touch "$BATS_TEST_TMPDIR/prompted"; return 1; }
    run_step() { touch "$BATS_TEST_TMPDIR/applied"; return 1; }
    reconcile_profile_artifacts
    [ "$changed" = false ]
    [ "$pending" = false ]
    [ ! -e "$BATS_TEST_TMPDIR/prompted" ]
    [ ! -e "$BATS_TEST_TMPDIR/applied" ]
}

@test "nonempty plans still require consent and are not applied when declined" {
    DOTFILES_LOG_FILE="$BATS_TEST_TMPDIR/log"
    DOTFILES_VERBOSE=false
    local changed=false pending=false
    mise() {
        case "$*" in
        '-C / bootstrap packages status --missing') return 1 ;;
        *) printf 'planned change\n' ;;
        esac
    }
    confirm() { printf '%s\n' "$1" >>"$BATS_TEST_TMPDIR/prompts"; return 1; }
    run_step() { touch "$BATS_TEST_TMPDIR/applied"; return 1; }
    reconcile_profile_artifacts
    [ "$changed" = false ]
    [ "$pending" = true ]
    [ "$(wc -l <"$BATS_TEST_TMPDIR/prompts" | tr -d ' ')" = 3 ]
    [ ! -e "$BATS_TEST_TMPDIR/applied" ]
}

@test "approved missing profile packages use shared reviewed installer" {
    DOTFILES_LOG_FILE="$BATS_TEST_TMPDIR/log"
    DOTFILES_VERBOSE=false
    local changed=false pending=false
    mise() {
        case "$*" in
        '-C / bootstrap packages status --missing') return 1 ;;
        '-C / bootstrap packages apply --dry-run') printf 'package plan\n' ;;
        '-C / install --dry-run') printf 'mise all tools are installed\n' ;;
        '-C / dot apply --dry-run') printf 'mise files: all files are applied\n' ;;
        *) return 9 ;;
        esac
    }
    confirm() { [[ "$1" == 'Install previewed OS packages and configure required package sources?' ]]; }
    detect_os() { printf 'debian\n'; }
    install_reviewed_packages() {
        [ "$*" = 'debian mise' ] || return 1
        touch "$BATS_TEST_TMPDIR/applied"
    }
    reconcile_profile_artifacts
    [ "$changed" = true ]
    [ "$pending" = false ]
    [ -e "$BATS_TEST_TMPDIR/applied" ]
    grep -q 'package plan' "$DOTFILES_LOG_FILE"
}

@test "discover owned profiles across pages and exclude archived, malformed and built-in names" {
    run profile_repositories owner <<'JSON'
[
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-work","private":true},
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-personal"},
  {"owner":{"login":"owner"},"archived":true,"name":".dotfiles-profile-old"},
  {"owner":{"login":"other"},"archived":false,"name":".dotfiles-profile-foreign"}
]
[
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-home-server"},
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-work"},
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-aws"},
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-opencode"},
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-bad--name"},
  {"owner":{"login":"owner"},"archived":false,"name":"unrelated-repo"}
]
JSON
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf '%s\n' owner/.dotfiles-profile-{home-server,personal,work})" ]
}

@test "work can be added and removed alongside personal and an optional module" {
    echo 'env = ["personal","opencode"]' >"$rc"
    edit_environment "$rc" add work
    enabled_profile "$(edit_environment "$rc" read)" work
    edit_environment "$rc" remove work
    [ "$(edit_environment "$rc" read)" = '["personal","opencode"]' ]
}

module_fixture() {
    local module
    for module in aws opencode; do
        ln -s "$ROOT/src/modules/$module/config.$module.toml" "$BATS_TEST_TMPDIR/config.$module.toml"
    done
    run_step() { shift; "$@"; }
}

@test "existing profiles gain missing modules once and keep shared and manual choices" {
    module_fixture
    local changed=false pending=false
    confirm() { echo "$1" >>"$BATS_TEST_TMPDIR/prompts"; }
    echo 'env = ["manual","personal"] # keep' >"$rc"
    echo '["opencode","aws","aws"]' >"$BATS_TEST_TMPDIR/modules.json"
    enable_profile "$BATS_TEST_TMPDIR" personal "$rc"
    enable_profile "$BATS_TEST_TMPDIR" personal "$rc"
    echo '["aws"]' >"$BATS_TEST_TMPDIR/modules.json"
    enable_profile "$BATS_TEST_TMPDIR" work "$rc"
    [ "$(wc -l <"$BATS_TEST_TMPDIR/prompts" | tr -d ' ')" = 2 ]
    [ "$(edit_environment "$rc" read)" = '["manual","personal","aws","opencode","work"]' ]
    edit_environment "$rc" remove personal
    [ "$(edit_environment "$rc" read)" = '["manual","aws","opencode","work"]' ]
    grep -q '# keep' "$rc"
}

@test "declining dependencies leaves profile and modules disabled" {
    module_fixture
    local pending=false
    confirm() { return 1; }
    echo '["opencode"]' >"$BATS_TEST_TMPDIR/modules.json"
    enable_profile "$BATS_TEST_TMPDIR" home-server "$rc"
    [ "$pending" = true ]
    [ ! -e "$rc" ]
}

@test "reject unknown, malformed, linked or unprovisioned dependencies before writing" {
    confirm() { return 0; }
    run_step() { shift; "$@"; }
    for value in '["../x"]' '["aws"] []' '{}' '["aws",1]' '["aws"]' ''; do
        echo "$value" >"$BATS_TEST_TMPDIR/modules.json"
        run enable_profile "$BATS_TEST_TMPDIR" work "$rc"
        [ "$status" -ne 0 ]
        [ ! -e "$rc" ]
    done
    ln -sf "$rc" "$BATS_TEST_TMPDIR/modules.json"
    run profile_modules "$BATS_TEST_TMPDIR"
    [ "$status" -ne 0 ]
}

sample_module() {
    ROOT="$BATS_TEST_TMPDIR/base"
    sample="$ROOT/src/modules/sample-tool"
    mkdir -p "$sample" "$ROOT/src/modules/helper"
    touch "$sample/config.sample-tool.toml" "$ROOT/src/modules/helper/mise.toml"
    ln -s "$sample/config.sample-tool.toml" "$BATS_TEST_TMPDIR/config.sample-tool.toml"
    printf '%s\n' '#!/usr/bin/env bash' 'echo ran >>"$BATS_TEST_TMPDIR/runs"' 'exit "${TEST_STATUS:-0}"' >"$sample/install.sh"
    chmod +x "$sample/install.sh"
}

@test "a new module reserves its name, resolves dependencies and installs once" {
    sample_module
    local pending=false changed=false
    [ "$(available_modules)" = '["sample-tool"]' ]
    run profile_repositories owner <<'JSON'
[
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-sample-tool"},
  {"owner":{"login":"owner"},"archived":false,"name":".dotfiles-profile-other"}
]
JSON
    [ "$status" -eq 0 ]
    [ "$output" = owner/.dotfiles-profile-other ]
    confirm() { return 0; }
    run_step() { shift; "$@"; }
    echo '["sample-tool"]' >"$BATS_TEST_TMPDIR/modules.json"
    enable_profile "$BATS_TEST_TMPDIR" first "$rc"
    enable_profile "$BATS_TEST_TMPDIR" second "$rc"
    [ "$(edit_environment "$rc" read)" = '["first","sample-tool","second"]' ]
    run_module_installers "$rc" '["first"]'
    [ ! -e "$BATS_TEST_TMPDIR/runs" ]
    changed=false
    TEST_STATUS=10 run_module_installers "$rc" "$(edit_environment "$rc" read)"
    [ "$changed" = true ]
    [ "$(cat "$BATS_TEST_TMPDIR/runs")" = ran ]
}

@test "module installers handle no-op, decline and failure separately" {
    sample_module
    local pending=false changed=false
    run_module_installers "$rc" '["sample-tool"]'
    [ "$changed" = false ]
    [ "$pending" = false ]
    TEST_STATUS=20 run_module_installers "$rc" '["sample-tool"]'
    [ "$pending" = true ]
    export TEST_STATUS=7
    run run_module_installers "$rc" '["sample-tool"]'
    [ "$status" -ne 0 ]
    [[ "$output" == *"sample-tool (exit 7)"* ]]
}

@test "discovery and installer dispatch reject symlinks outside Base" {
    sample_module
    mv "$sample/install.sh" "$BATS_TEST_TMPDIR/foreign"
    ln -s "$BATS_TEST_TMPDIR/foreign" "$sample/install.sh"
    run run_module_installers "$rc" '["sample-tool"]'
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/runs" ]
    mv "$sample" "$BATS_TEST_TMPDIR/external"
    ln -s "$BATS_TEST_TMPDIR/external" "$sample"
    [ "$(available_modules)" = '[]' ]
}

picker_fixture() {
    module_fixture
    changed=false
    pending=false
    gum() {
        printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/args"
        cat >"$BATS_TEST_TMPDIR/options"
        printf '%s\n' "$choice"
    }
    confirm() { return 0; }
    reconcile_profile_artifacts() { touch "$BATS_TEST_TMPDIR/reconciled"; }
    run_module_installers() { echo "$2" >"$BATS_TEST_TMPDIR/active"; }
}

@test "worker can enable OpenCode alone, retry setup and disable it offline" {
    picker_fixture
    choice=opencode
    select_modules "$rc" '[]'
    [ "$(edit_environment "$rc" read)" = '["opencode"]' ]
    [ "$(cat "$BATS_TEST_TMPDIR/active")" = '["opencode"]' ]
    rm "$BATS_TEST_TMPDIR/reconciled"
    select_modules "$rc" '["opencode"]'
    grep -Fxq opencode "$BATS_TEST_TMPDIR/args"
    [ -e "$BATS_TEST_TMPDIR/reconciled" ]
    choice=''
    select_modules "$rc" '["opencode"]'
    [ "$(edit_environment "$rc" read)" = '[]' ]
}

@test "active profile dependencies are labelled and excluded from optional choices" {
    picker_fixture
    mkdir -p "$BATS_TEST_TMPDIR/conf.d/work"
    echo '["aws"]' >"$BATS_TEST_TMPDIR/conf.d/work/modules.json"
    echo 'env = ["work","custom","aws","opencode"] # keep' >"$rc"
    choice=''
    run select_modules "$rc" "$(edit_environment "$rc" read)"
    [ "$status" -eq 0 ]
    [[ "$output" == *"locked): aws"* ]]
    [ "$(cat "$BATS_TEST_TMPDIR/options")" = opencode ]
    [ "$(edit_environment "$rc" read)" = '["work","custom","aws"]' ]
    grep -q '# keep' "$rc"
}

@test "cancellation and declined module changes leave the selection intact" {
    picker_fixture
    choice=opencode
    confirm() { return 1; }
    select_modules "$rc" '[]'
    [ ! -e "$rc" ]
    gum() { return 130; }
    confirm() { return 0; }
    select_modules "$rc" '[]'
    [ ! -e "$rc" ]
    [ ! -e "$BATS_TEST_TMPDIR/reconciled" ]
}

@test "invalid dependency data blocks removal before prompting" {
    picker_fixture
    mkdir -p "$BATS_TEST_TMPDIR/conf.d/work"
    echo '["missing"]' >"$BATS_TEST_TMPDIR/conf.d/work/modules.json"
    echo 'env = ["work","aws"]' >"$rc"
    run select_modules "$rc" "$(edit_environment "$rc" read)"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/options" ]
    [ "$(edit_environment "$rc" read)" = '["work","aws"]' ]
}
