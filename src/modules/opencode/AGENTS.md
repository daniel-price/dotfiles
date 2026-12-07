# Development environment

The workspace is an isolated Linux checkout. The launcher has installed the
tools declared by the project's mise configuration before starting OpenCode.

- Read the project's AGENTS.md and follow its documented development workflow.
- Run `mise tasks ls` to discover available project tasks. Prefer the project's
  `mise run setup` (when dependencies need installing), `mise run lint` and
  `mise run test` when defined. Do not assume a task exists; otherwise follow
  the repository's own instructions. Use `mise exec -- COMMAND` where needed.
- Verify changes using the relevant tests and lint checks. Report the commands
  actually run and any blockers; never claim an unexecuted check passed.
- Do not install host software, request privileged containers, or alter the
  project's tool pins merely to make the environment work. If OS packages or
  external services are missing, report the requirement.
