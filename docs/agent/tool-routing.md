# Thoroughly tool exceptions

Use [Reinsly’s workflows](../../AGENTS.md#workflow-owners) with the [reviewed pair and preferences](../../.reinsly/config.toml). Manual [contributions](../../CONTRIBUTING.md) require neither plugin.

**Maintainers.** From the project root, run `reinsly verify-install` using the absolute path to installed Core’s `bin/reinsly` (Python 3.11+). It discovers the local Git marketplace and both cached packages. For an approved update, append `--candidate <full-reviewed-revision>`. This prints the two proposed pin lines without writing them. Review and save them, then rerun without `--candidate`.

If Core lacks that command, independently match the marketplace Git revision and offline fingerprint against the pin, then compare both installed versions, file bytes and executable modes with that revision. After either check, use the same launcher for `explain --json` and `validate --scope project --deep`. These diagnostics cannot satisfy [local gates](validation.md).

- **Continuity.** The stock Context Mode marketplace plugin can automatically capture prompts, commands and tool output locally and replay context. The [private checkpoint](session-continuity.md) alone carries task state. Replay cannot establish approval or current evidence. Keep Reinsly hooks and reminders off. Never grant trust or add handlers.
- **Privacy.** Keep credentials, personal paths, raw logs, settings and checkpoints out of Context Mode. Verify capture and replay are off before opening private material or running commands that could expose it, including at startup and resume. Otherwise use only sanitized public inputs and pause work that needs private state.
- **Host checks.** Use fresh Codex app-server probes from the checkout with public inputs only. Check `hooks/list` and `mcpServerStatus/list` for the stock plugin. For private work apply `-c plugins.context-mode@context-mode.enabled=false` to both the probe and a fresh Codex session. Require no Context Mode hooks, server or tools and no hook warnings or errors. Leave installation and trust unchanged. Keep Reinsly automatic session titles off.
- **Swift.** Check [Serena](../../.serena/project.yml) against Thoroughly and use ast-grep for structural changes. After configuration changes verify a fresh session, run `rtk proxy serena project health-check .` (unsupported RTK command) and resolve app and Core symbols. Keep overrides in `.serena/project.local.yml`.
- **Mac.** Use local macOS for Xcode, filesystem, permission, signing, model and UI evidence. Static analysis may run elsewhere. Verify MobileBuildMCP defaults against the actual project, scheme and Mac destination. For unsupported actions use the [SwiftPM and Xcode routes](validation.md#reproduce-the-baseline). Simulators cannot prove Mac behavior. Use Peekaboo on the exact app window. Record capability failures before any equivalent fallback.
- **Remote.** Use the authorized connector and read-only Git queries for exact refs. No CI inspection unless requested.
- **Size.** Report production additions plus deletions including new files as N/500 for awareness only. Use `change-size --base <base> --json` or count manually. Reconcile missing paths and partial results.

Keep the first bounded failure, command and environment. Verify fallback evidence independently. Never weaken permissions. Run `rtk python3 -B -m unittest discover -s Tests/Governance` offline. For rollback suspend delegation and restore compatible project instructions and settings together before changing readers. Verify local safeguards with plugins disabled and preserve all outstanding receipts.

## Shared hook readiness

The pinned Core and Apple pair supports schema 2. Version labels alone cannot identify compatible readers. Keep all four parent switches explicitly false. Omitting a parent can restore an enabled default. Schema 2 leaves individual routes and guards off by default. Keep routing at `guide`. Provider continuity, the capture check, local review, title checks and stop conditions remain mandatory even when both plugins are absent.

Parent switches suppress decisions. The host can still start a registered handler and pass it event input before the policy check. Always verify isolation separately.

The following is a **simulation fixture only**. It replaces the entire `hooks` value in memory. Never append it to the project config.

```toml
[hooks]
session_start = true
pre_tool_use = true
post_tool_use = true
stop = false

[hooks.session]
presence = true

[hooks.routing]
shell = true
markdown = true
semantic = true
logs = true
apple = true
```

For a separately authorized activation, verify the pinned pair and inspect effective settings first. Require a separate trust review and fresh `hooks/list` evidence of exactly one trusted Core handler for each proposed event. Modified, untrusted, missing or duplicate handlers block activation. Keep Stop off. Never add a project handler or change the stock provider.

Prove actual delivery in an authorized isolated trial with public synthetic inputs before changing this checkout. Check CLI presence at startup, a matching command per route, Apple destination and Swift patch reminders, and recovery advice for a missing tool (PostToolUse has no child switch). Repeat identical inputs in one session and check compliant commands and successes. Require one advisory per distinct example, silence on repeats and controls, and no denial, title, continuity prompt or Stop effect. Inventory and simulated dispatch alone cannot prove delivery.

Only after those checks, review the exact fixture as a project change together with the off-state instructions and tests. On drift or duplicate advice, suspend delegation and restore the four false parents without child tables. Recheck effective settings, deep validation and offline gates. For an older reader restore the matching schema 1 pins, policy, tests and guidance together before reuse.
