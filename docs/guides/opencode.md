# OpenCode sandbox

Pop!_OS only. Select the `opencode` [mise module](mise-modules.md).

```sh
cd /path/to/personal-git-repo
,opencode --dry-run
,opencode
# Expose a specific host directory read-only, without mounting your home:
,opencode --read-path ~/.config/nvim
```

The launcher offers to install [Podman](podman.md) if missing. The shared
Debian image includes pinned OpenCode and mise, Bash, Git, jq, ripgrep and
common compiler tools. OpenCode automatic updates are disabled.

## Project development environment

At launch, review the project's mise configuration, install hooks and tasks,
then approve trusting it for this session. The launcher runs `mise install`
(using `--locked` if a root `mise.lock` exists), then starts OpenCode with
`mise exec`. If installation fails, the agent does not start. No project code
is executed on the host. Approval applies to the project for the whole session,
including changes to its configuration; it is not a permanent host trust grant.

Projects can declare their runtimes in `mise.toml` and expose tasks:

```toml
[tools]
node = "22.16.0"

[tasks.setup]
run = "npm ci"

[tasks.test]
run = "npm test"

[tasks.lint]
run = "npm run lint"
```

The image's global AGENTS.md guides agents to use available project tasks and
the project's own instructions. Setup tasks are run by the agent when needed,
not automatically on every launch. Projects without mise can use their own
documented commands.

Installed tools and npm, pip, Gradle and XDG caches persist in a separate
project/profile-specific volume printed by `--dry-run`. Dependencies installed
inside the workspace (such as node_modules) persist in the checkout. Remove
only the reported development-cache volume with `podman volume rm VOLUME_NAME`
after exiting to reset it without deleting sessions. Other package-manager
caches may require project-specific configuration. Extra OS packages or services
need an explicit profile extension or a future Dev Container workflow.

Local image tags include a content hash of the build context and parent image tag.
Changing a build input prompts for a new build; unchanged inputs reuse the cached
image. Profile images also rebuild when the shared image changes. Session volumes
are independent of image tags. Older cached images are left untouched.

## Read-only host paths

Pass `--read-path DIR` (repeatable) to inspect specific host directories that
are outside the selected checkout. Paths must be absolute, resolved directories
inside your home; the launcher refuses your home root, the project checkout, and
credential or private state directories (or their parent directories) such as
`.ssh`, `.gnupg`, `.aws`, `.config/gh`, `.config/atuin`, and dotfiles logs.

Before dry-run or launch, the launcher creates a private temporary snapshot
containing bounded UTF-8 text files. Symlinks, Git metadata and binary files
are omitted from the snapshot (never mounted); sensitive names such as
`.env`, `id_ed25519`, `credentials.json` and `*.pem` are refused. Text in
test fixtures, snippets, dependencies and minified assets is not exempted by
the wrapper. Individual text files are limited to 16 MiB, the snapshot to
256 MiB and 50,000 entries. Narrow the scope if limits are exceeded.

The pinned Base Gitleaks tool scans the snapshot with its built-in detection
rules and bounded decoding, inside an isolated Linux network namespace
(`unshare`). No scanner output or matched secret values are logged.
Missing tools, unsupported network namespaces, findings, timeouts, or scan
errors block launch; run the reviewed bootstrap if Gitleaks is missing.
No scanning tool can guarantee that content is free of secrets.

Each approved snapshot is mounted at `/tmp/host-ro<absolute-path>` with
`ro,nosuid,nodev,noexec`. Subsequent host changes are not visible; restart
to refresh. The temporary copy is deleted on normal exit or refusal
(and catchable termination); an abrupt kill can leave a private temporary
directory in `/tmp`. Dry-run creates and deletes the same snapshot without
touching Podman. Read-only mounts still let the agent **read and transmit**
file contents to your model provider, so only share material you are willing
to send off-machine.

## Credentials

```sh
,opencode --credential-env ANTHROPIC_API_KEY
```

Also supports `OPENAI_API_KEY` and `OPENROUTER_API_KEY`. Authentication saved by OpenCode inside the container persists in its private data volume; forwarded environment variables are not written there by the launcher.

## Resume sessions

```sh
,opencode -c
,opencode -s ses_YOUR_SESSION_ID
```

Use the same project and profile for each launch. Session data is stored in a
dedicated rootless Podman named volume, not in Git or the host home.
Sessions from before this feature cannot be recovered from removed containers.
The volume is reported during `--dry-run`. To permanently delete its sessions
and saved authentication, exit OpenCode and explicitly run
`podman volume rm VOLUME_NAME` with that reported name. Bootstrap and cleanup
do not remove the volume.

## Crash recovery

The launcher restores the terminal settings on exit and disables TUI mouse
tracking on abnormal exits. It reports nonzero exit codes and saves private
diagnostic metadata under `~/.local/state/dotfiles/logs/opencode-*/diagnostics.log`.
The container's exit status and OOM flag are inspected before removing it;
raw logs, credentials and conversation contents are not copied. Running
containers are not forcibly removed. A SIGKILL of the launcher itself cannot
be handled; run `stty sane; reset` if terminal recovery is needed.

Exit 139 indicates a segmentation fault; 137 indicates SIGKILL (not
necessarily OOM). PID exhaustion cannot be established from the exit code
alone. Session and development-cache volumes are not removed.

## Isolation

- Only the selected repository and its dedicated OpenCode data and development-cache volumes are mounted read/write; host home and credentials are not mounted.
- Only explicitly approved, scanned `--read-path` text snapshots are visible read-only (noexec); their contents can still be transmitted to providers.
- The agent can modify or transmit any file in that repository and use explicitly passed credentials.
- Outbound networking is enabled. Use a separate VM for untrusted or unattended work.
- Image versions are pinned by tag, not digest.

[CLI reference](cli.md#opencode-sandbox)

## Profile images

An explicitly selected profile may call the Base launcher with `--profile-dir DIR`.
The profile's `containers/opencode/Containerfile` extends the shared local image
using `ARG OPENCODE_IMAGE` and `FROM ${OPENCODE_IMAGE}`. Extensions now use
Debian (apt, not apk) and must retain the shared entrypoint. Review its build context
before approving the build. Base owns the upstream version and runtime isolation.
