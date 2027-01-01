# Repository layout

| Path | Purpose |
| --- | --- |
| `src/` | Self-contained runtime |
| `src/home/` | Files deployed into the user's home |
| `src/bin/` | Public commands |
| `src/lib/` | Shared implementation |
| `src/lib/setup/` | Provisioning and lifecycle operations |
| `src/modules/` | Optional modules, including container definitions |
| `src/mise.toml` | Machine provisioning manifest |
| `src/homebrew/` | Reviewed macOS Base package recipes and lock metadata |
| `dev/` | Development tooling, tests and generators |
| `docs/` | Documentation |
| `.github/` | CI and PR metadata |

Deleting `dev/` and `docs/` must not affect the installed environment. Runtime code must not depend on these directories. Root-level configuration is retained only when required by tooling (for example Lefthook and Zensical, whose project root must contain the generated site).
