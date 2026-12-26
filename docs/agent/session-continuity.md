# Private checkpoint

Use one ignored `.agents/local/<phase>-<behavior>.md` file per active Medium+ task. Verify the path with Git check-ignore before writing. Keep actual logs and user data out of tracked files. A single-turn low-risk edit only needs a concise report.

Reconcile the current request, original session start, worktree, branch, base, HEAD, dirt, live outcome and pending review before resumed discovery or edits, including after compaction. Replace the resume line in place. If stale or missing, perform recovery-only checks first. Do not promote a summary, configuration setting or old reviewer outcome to evidence.

A missing or invalid start time, a session at least 24 hours old or reported mixed context requires a bounded handoff and a new session. Keep the original start across compaction. Keep only current decision state in active context. Compact after reconnaissance, validation or a completed milestone. Keep handoffs around 500 words and point to separate evidence.

```text
Task / phase / behavior / stop condition
Resume gate: pending
Session ID / session_started_at_utc / reconciled UTC
Checkout / branch / base / HEAD / dirty paths / diff digest
Production +/- / estimate / risk / approval / local or cloud / proof owner
Profile / tools / skills / model recommended, requested, verified effective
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
