# Local delivery and release

Keep changes local until explicitly authorized. Never commit directly to main, force-push, merge, change visibility or publish artifacts without authority. A branch-only request stops at the pushed head. Merge, signing and publication each require separate approval.

## Branches and commits

Use the [shared delivery method](../../AGENTS.md#workflow-owners). Branches use `feat/`, `fix/`, `hotfix/`, `chore/` or `release/` and a short lowercase hyphenated name. [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) subjects and PR titles must end with exactly one 🐈. Use a lowercase type and optional lowercase scope, imperative wording and a single line.

## Pull request titles

Thoroughly squash-merges. Use the reviewed subject for a single change or summarize the combined outcome, excluding receipt subjects and incidental fixes. Reuse an existing PR and follow the [template](../../.github/pull_request_template.md).

1. Before committing, creating a PR or editing its title, run the [local checker](../../Scripts/check_pr_title.py) on the exact proposed subject or title. Check meaning separately. Stop on failure.
2. Send that value unchanged through the [authorized route](tool-routing.md). Preserve unrelated titles. Compare the saved value without normalizing it and verify base/head refs and revisions, draft state and requested metadata.
3. Resolve ambiguous writes by repository, head and base before retrying. Stop on someone else’s conflicting edit.

```sh
rtk python3 Scripts/check_pr_title.py "$title"
rtk python3 Scripts/check_pr_title.py "$title" --actual "$saved_title"
rtk python3 -B -m unittest discover -s Scripts/Tests/Shipping
```

## Delivery checks

- Require the [review receipts](validation.md) for the exact candidate. Check base, HEAD, file modes, diff hygiene, new files, [public identities and privacy](../../CONTRIBUTING.md#before-sharing-a-patch). Block on regressions or missing evidence.
- Apply the [channel gates](../channels.md#release-gates) and record the artifact digest. Inspect entitlements, executables, subprocesses and installation instructions. Reject elevated privileges, blanket access, fixtures, private identifiers, personal logs, signing secrets, development overrides and assets without verified rights. Check denial, busy and protected states in the applicable signed build.
- Verify icon, bundle identity, minimum OS, architectures and launch away from source. Ad-hoc signing proves local packaging only. Keep Direct and Store decisions separate.
- Preserve [recovery records](../recovery.md) and approved rules on rollback. Disable uncertain behavior. Reverting source cannot recover a trashed item.
