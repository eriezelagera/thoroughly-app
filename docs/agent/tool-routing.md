# Tool routing

These routes apply to maintainers using an agent. For a manual build or patch, follow the [contributor guide](../../CONTRIBUTING.md). Xcode and Swift do not require the tools below.

## Local settings

Share the [reviewer role](../../.codex/agents/priority-reviewer.toml), [project skills](../../.agents/skills) and [Serena settings](../../.serena/project.yml). Keep personal instructions, service connections, account identifiers, absolute checkout paths and review receipts outside tracked files. Use the [private checkpoint](session-continuity.md) for local evidence. Never place private configuration in a shared role or skill.

At startup read the user's local tool instructions if present, check available capabilities and verify the selected project. Record unavailable routes explicitly. Use installed equivalents when their proof is equivalent, and state any weaker evidence.

| Need | Route |
| --- | --- |
| Shell, Git and Markdown | RTK and MDQ where installed. Use proxy for unsupported forms or exact raw output and explain why. |
| Swift owners, consumers, symbols | Serena initial instructions, activate the actual Thoroughly checkout and verify symbol lookup. Use ast-grep for structural syntax changes. |
| Repeated large evidence | Context Mode when available. Keep inputs local, bounded and sanitized. |
| Native build and tests | Check MobileBuildMCP session defaults and available macOS actions. If unsupported, use SwiftPM and Xcode CLI from the repository root with the local Core package as in [validation](validation.md). No simulator proof for Mac behavior. |
| Visual state | Peekaboo primitives against the exact app window. Record a capability failure before using another permitted native observation route. |
| Remote metadata | Authorized connector, with read-only Git ref queries for exact refs. Do not inspect CI unless requested. |

Keep the first failed command, environment and bounded error. Verify each fallback independently. Configured tooling or a registered role does not establish runtime availability. Never weaken permissions to enable tooling.

## Serena

Use the shared [project configuration](../../.serena/project.yml) from the repository root. It enables Swift, Bash and Markdown, uses the LSP backend and REPL, and keeps Serena memories disabled. Keep personal overrides in `.serena/project.local.yml`. Caches, logs, memories and overrides are ignored.

After changing the configuration, verify it in a fresh session. Run `rtk proxy serena project health-check .` using the CLI route that RTK does not filter. Confirm that the active project is Thoroughly and resolve a symbol in both the app and the local Core package. Prefer scoped symbol and reference lookups over broad text searches. Use native patches for exact edits.
