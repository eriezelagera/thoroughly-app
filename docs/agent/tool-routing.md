# Thoroughly tool exceptions

Use [Reinsly’s workflows](../../AGENTS.md#workflow-owners) with the [reviewed pair and preferences](../../.reinsly/config.toml). Manual [contributions](../../CONTRIBUTING.md) require neither plugin.

**Maintainers.** From the project root, run `reinsly verify-install` using the absolute path to installed Core’s `bin/reinsly` (Python 3.11+). It discovers the local Git marketplace and both cached packages. For an approved update, append `--candidate <full-reviewed-revision>`. This prints the two proposed pin lines without writing them. Review and save them, then rerun without `--candidate`.

If Core lacks that command, independently match the marketplace Git revision and offline fingerprint against the pin, then compare both installed versions, file bytes and executable modes with that revision. After either check, use the same launcher for `explain --json` and `validate --scope project --deep`. These diagnostics cannot satisfy [local gates](validation.md).

- **Continuity.** The stock Context Mode marketplace plugin can automatically capture prompts, commands and tool output locally and replay context. The [private checkpoint](session-continuity.md) alone carries task state. Replay cannot establish approval or current evidence. Reinsly provides tool guidance only. Keep its continuity prompts, automatic titles and Stop effects off. Never grant trust or add handlers.
- **Privacy.** Keep credentials, personal paths, raw logs, settings and checkpoints out of Context Mode. Verify capture and replay are off before opening private material or running commands that could expose it, including at startup and resume. Otherwise use only sanitized public inputs and pause work that needs private state.
- **Host checks.** Use fresh Codex app-server probes from the checkout with public inputs only. Check `hooks/list` and `mcpServerStatus/list` for the stock plugin. For private work apply `-c plugins.context-mode@context-mode.enabled=false` to both the probe and a fresh Codex session. Require no Context Mode hooks, server or tools and no hook warnings or errors. Leave installation and trust unchanged. Keep Reinsly automatic session titles off.
- **Swift.** Check [Serena](../../.serena/project.yml) against Thoroughly and use ast-grep for structural changes. After configuration changes verify a fresh session, run `rtk proxy serena project health-check .` (unsupported RTK command) and resolve app and Core symbols. Keep overrides in `.serena/project.local.yml`.
- **Mac.** Use local macOS for Xcode, filesystem, permission, signing, model and UI evidence. Static analysis may run elsewhere. Verify MobileBuildMCP defaults against the actual project, scheme and Mac destination. For unsupported actions use the [SwiftPM and Xcode routes](validation.md#reproduce-the-baseline). Simulators cannot prove Mac behavior. Use Peekaboo on the exact app window. Record capability failures before any equivalent fallback.
- **Remote.** Use the authorized connector and read-only Git queries for exact refs. No CI inspection unless requested.
- **Size.** Report production additions plus deletions including new files as N/500 for awareness only. Use `change-size --base <base> --json` or count manually. Reconcile missing paths and partial results.

Keep the first bounded failure, command and environment. Verify fallback evidence independently. Never weaken permissions. Run `rtk python3 -B -m unittest discover -s Tests/Governance` offline. For rollback suspend delegation and restore compatible project instructions and settings together before changing readers. Verify local safeguards with plugins disabled and preserve all outstanding receipts.

## Shared hook policy

The verified Core and Apple pair uses schema 2. Check both pins even when version labels match. The project enables these shared settings once in [config.toml](../../.reinsly/config.toml).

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

SessionStart reports CLI presence only. PreToolUse offers guidance for the five routes, including Swift patches and Apple destinations. PostToolUse offers missing-tool recovery without a child switch. Keep routing at `guide`, guards off and Stop explicitly false. Registered handlers can receive input even when their decisions are disabled. Always verify capture isolation separately. Provider continuity, local review, title checks and stop conditions apply offline and with either plugin absent.

Before enabling or restoring these effects, verify the installed pair and effective settings. Require separate trust review and fresh `hooks/list` evidence on each host of one trusted, enabled Core handler per event. Missing, modified, untrusted or duplicate handlers block activation. Never add project handlers or change the stock provider.

Prove delivery with public synthetic inputs on each isolated host. Check CLI presence, one command per route, Swift patch and Apple destination reminders, and missing-tool recovery. Expect nine distinct hints once each. Repeat inputs within the same turn and check compliant commands and unrelated successes for silence. Reject denials, duplicate advice, title changes, continuity prompts or Stop effects. Inventory and standalone simulation alone cannot prove delivery.

On drift, suspend delegation. For an authorized rollback replace the entire hooks section with four explicit false parents under `[hooks]`, removing both child tables. Omitted parents can default on. Restore matching pins, guidance and tests together, then recheck effective settings, deep validation and offline gates before reuse.
