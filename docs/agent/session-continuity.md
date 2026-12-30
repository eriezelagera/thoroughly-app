# Private checkpoint

Use the [shared checkpoint workflow](../../AGENTS.md#workflow-owners) with one ignored `.agents/local/<phase>-<behavior>.md` per Medium+ task. This record alone carries task state. Verify Git exclusion, ownership and absence from the index before writing. Keep logs and personal data out. A single-turn low-risk edit needs only a report.

Before resumed discovery or edits, including after compaction, reconcile the fields below against the live workspace and replace the resume line in place. If stale or missing, perform recovery-only checks first. Summaries, settings and old verdicts cannot prove current state. Record knowns, uncertainties, what would settle them and any outstanding resource obligations. Resolve design blockers before edits.

A missing or invalid start time, a session at least 24 hours old or reported mixed context requires a bounded handoff and a new session. Keep the original start across compaction. Keep only current decision state in active context. Compact after reconnaissance, validation or a completed milestone. Keep handoffs around 500 words and point to separate evidence.

```text
Task / phase / behavior / stop condition
Resume gate: pending
Session ID / session_started_at_utc / reconciled UTC
Checkout / branch / base / HEAD / dirty paths / diff digest
Production +/- / estimate / risk / approval / local or cloud / proof owner
Profile (standard local, complex cross-feature, consequential authority/recovery/concurrency) / tools / skills / model recommended, requested, verified effective
Authority / inputs / outputs / consumers / forbidden states
Transitions / cancellation / retries / stale results / recovery
Compatibility / old path / exclusions / rollback / acceptance
Preflight P0/P1: not-run
Independent preflight P0/P1: not-run
Postflight P0/P1: not-run
Independent postflight P0/P1: not-run
Proof / artifact / remaining gaps / next authorized action
```

Each receipt includes reviewer, mode, time, exact artifact, findings and limitations. Use not-required with a reason only where the review matrix allows it. Preserve superseded evidence privately. Stop at a requested phase boundary. Never start a follow-up phase on the strength of a green checkpoint.
