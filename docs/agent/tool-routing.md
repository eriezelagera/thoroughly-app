# Thoroughly tool exceptions

Use [Reinsly’s workflows](../../AGENTS.md#workflow-owners) with the [reviewed pair and preferences](../../.reinsly/config.toml). Manual [contributions](../../CONTRIBUTING.md) require neither plugin.

**Maintainers.** From the project root, run `reinsly verify-install` using the absolute path to installed Core’s `bin/reinsly` (Python 3.11+). It discovers the local Git marketplace and both cached packages. For an approved update, append `--candidate <full-reviewed-revision>`. This prints the two proposed pin lines without writing them. Review and save them, then rerun without `--candidate`.

If Core lacks that command, independently match the marketplace Git revision and offline fingerprint against the pin, then compare both installed versions, file bytes and executable modes with that revision. After either check, use the same launcher for `explain --json` and `validate --scope project --deep`. These diagnostics cannot satisfy [local gates](validation.md).

- **Continuity.** Context Mode owns provider events and scoped retrieval. Leave Reinsly hooks and reminders off. Never grant trust or register duplicate handlers. Use the [private checkpoint](session-continuity.md) even without plugins. Keep personal settings, connections and receipts private.
- **Swift.** Check [Serena](../../.serena/project.yml) against Thoroughly and use ast-grep for structural changes. After configuration changes verify a fresh session, run `rtk proxy serena project health-check .` (unsupported RTK command) and resolve app and Core symbols. Keep overrides in `.serena/project.local.yml`.
- **Mac.** Use local macOS for Xcode, filesystem, permission, signing, model and UI evidence. Static analysis may run elsewhere. Verify MobileBuildMCP defaults against the actual project, scheme and Mac destination. For unsupported actions use the [SwiftPM and Xcode routes](validation.md#reproduce-the-baseline). Simulators cannot prove Mac behavior. Use Peekaboo on the exact app window. Record capability failures before any equivalent fallback.
- **Remote.** Use the authorized connector and read-only Git queries for exact refs. No CI inspection unless requested.
- **Size.** Report production additions plus deletions including new files as N/500 for awareness only. Use `change-size --base <base> --json` or count manually. Reconcile missing paths and partial results.

Keep the first bounded failure, command and environment. Verify fallback evidence independently. Never weaken permissions. Run `rtk python3 -B -m unittest discover -s Tests/Governance` offline. For rollback suspend delegation and restore compatible project instructions and settings together before changing readers. Verify local safeguards with plugins disabled and preserve all outstanding receipts.
