# Local delivery and release

Use a purpose branch such as `feat/review-window`, `fix/guard-moves`, `chore/validation` or `release/candidate`. Keep changes local until publication is requested. Never commit directly to main, force-push, merge, change repository visibility or publish artifacts without authority.

1. Verify the intended base, candidate HEAD, file modes, clean diff checks and complete task-owned file inventory. Review the integrated result including previously untracked paths. Keep unrelated changes untouched.
2. Require the [validation gates](validation.md) for the exact artifact. A regression or missing mandatory receipt closes delivery. Keep blocked work private with rollback and next steps.
3. Reject administrator requirements, privileged helpers, password requests and blanket permission flows. Inspect actual bundle entitlements, executable targets, subprocesses and install instructions. Review denial, busy state and protected data in the applicable signed build.
4. Check the approved icon, bundle identity, minimum OS, architecture coverage and launch away from the source checkout. Confirm the package contains no test fixtures, personal logs, signing secrets or development overrides. Record the artifact digest.
5. Check public rights for code, logo, sample assets and distribution, plus any private project identifiers in rules or fixtures. Never infer an open-source license. Never include another project's policies, private evidence, mockups or third-party icons by default.
6. Ad-hoc signing proves local packaging only. Public binaries require separate identity, notarization, entitlement and install evidence. Keep any store distribution decision separate.

For a rollback preserve local recovery records and approved personal rules. Disable affected behavior when safety is uncertain. A source revert cannot recover a trashed item.
