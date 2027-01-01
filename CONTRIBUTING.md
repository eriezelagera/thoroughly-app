# Contributing to Thoroughly

Thoroughly helps people understand what they’re about to move to the Trash. A useful contribution makes a result easier to verify or prevents a file from being moved by mistake.

Follow the [code of conduct](CODE_OF_CONDUCT.md). Report possible data loss, permission bypasses and privacy issues [privately](SECURITY.md).

## Contribution terms

You keep your copyright. By intentionally submitting code, documentation, tests or plugin rules for inclusion, you confirm you have permission to contribute them under the [Apache License 2.0](LICENSE), including any necessary employer authorization. The project accepts contributions under those terms without a separate contributor agreement. Flag exceptions before submitting.

Document third-party sources and permissions in [third-party notices](THIRD_PARTY_NOTICES.md). Discuss artwork separately under the [branding policy](BRANDING.md). Never submit private app data or personal plugin exports.

## Local setup

Start with [Build from source](README.md#build-from-source). The shared Xcode schemes and local Swift package work without a signing team, personal configuration, AI tools or a GitHub login. Use the [isolated fixture](TestSupport/Fixtures/README.md) for development scans. A separate checkout alone still has access to your real account.

The [agent instructions](AGENTS.md), reviewer role and Serena settings support optional maintainer workflows. The [tool guide](docs/agent/tool-routing.md) describes those integrations. You can contribute with Xcode and Swift alone.

Keep signing overrides in `Config/Local.xcconfig`, Serena overrides in `.serena/project.local.yml` and private test evidence in `.agents/local/`. These paths are ignored. Never copy credentials into shared configuration or put local exports inside the app’s synchronized source folders.

## Report a bug or suggest an app

[Open an issue](https://github.com/eriezelagera/thoroughly-app/issues) with the following details.

- Your macOS version and the affected app’s version.
- The steps you took, what you expected and what happened.
- For a scan result, the folder’s purpose and any lock or skip message.

Replace private paths, account names and project details with examples. Check screenshots for personal information before posting. If you suspect a folder contains important data, leave it unchecked. You can report the issue without moving anything.

## Propose a cleanup rule

Explain what creates the files, how the app recreates them and what must stay untouched. Describe what the user might notice after cleanup, such as a slower build or a repeated download.

Keep the rule narrowly scoped. Age, a missing app or a cache-like name alone cannot establish that a folder is disposable. If ownership or purpose is uncertain, keep the result review-only.

Start with the [v1 plugin guide](Plugins/README.md) and [template](Plugins/template.json). Edit [individual bundled files](Plugins/builtin/) and follow [catalog review](docs/plugin-catalog.md) for native changes. Include a synthetic match and negative fixtures for lookalikes, protected content, missing access, active work and replaced links. Describe expected lock reasons in plain language. Never include commands, executable predicates, absolute paths, traversal or grants.

Use the [community template and offline validator](Plugins/CONTRIBUTING.md) to check a proposal. Share a synthetic example in a rule issue. Keep personal exports private. A schema change needs versioned examples, malformed inputs, compatibility tests and reviewer approval. A proposal cannot enable cleanup. Community downloads remain disabled.

## Work on the app

Keep changes focused and use native Apple APIs.

| Area | Start here |
| --- | --- |
| Native window | [ThoroughlyApp](Thoroughly/App/ThoroughlyApp.swift) and [ReviewWindow, ReviewModel, FindingRow and FindingInspector](Thoroughly/Features/Review) |
| Allowed paths and drop filters | [Catalog.rules and Rule.matches](Packages/ThoroughlyCore/Sources/ThoroughlyCore/Catalog.swift) feed Dashboard and allowlist tests |
| Stale and missing apps | [AppInventory and Leftovers.rules](Packages/ThoroughlyCore/Sources/ThoroughlyCore/Leftovers.swift) determine fresh candidate membership. See LeftoversTests |
| Selection and confirmation | [SelectionState and SelectionPlan](Packages/ThoroughlyCore/Sources/ThoroughlyCore/Selection) project units and freeze intent for ConfirmationSheet, receipts and binding tests |
| Folder inspection | [InspectionTarget](Packages/ThoroughlyCore/Sources/ThoroughlyCore/Safety/InspectionTarget.swift), FolderAccessCoordinator and FolderPicker limit rescans to the granted folder without persisting a grant |
| Eligibility, dispatch and receipts | [Review.inspect](Packages/ThoroughlyCore/Sources/ThoroughlyCore/Review.swift) and [Activity.current, PathSafety, TrashCoordinator.run and MoveJournal](Packages/ThoroughlyCore/Sources/ThoroughlyCore/Safety) enforce the [move contract](docs/agent/moves.md) |
| Regression tests | [ThoroughlyCoreTests](Packages/ThoroughlyCore/Tests/ThoroughlyCoreTests) |
| Product and workflow tests | [Integration](ThoroughlyTests), [UI](ThoroughlyUITests) and [fixtures](TestSupport/Fixtures) |
| Build and distribution | [Xcode project](Thoroughly.xcodeproj), [Core package](Packages/ThoroughlyCore/Package.swift), [Direct build](Build.command), [bundle identity](Config/Info.plist), [channels](docs/channels.md) and [resources](Thoroughly/Resources) |

## Run the tests

Run the offline catalog and tooling checks from the repository root. Plugin validation samples live under [Core test fixtures](Packages/ThoroughlyCore/Tests/ThoroughlyCoreTests/Fixtures/Plugins/). Keep the positive test copy in sync with [the starter template](Plugins/template.json).

```sh
python3 -B Scripts/generate_catalog.py --check
python3 -B -m unittest discover -s Scripts/Tests/DirectRelease
python3 -B -m unittest discover -s Scripts/Tests/Governance
python3 -B -m unittest discover -s Scripts/Tests/Shipping
```

Use disposable fixtures for new rules. Cover a valid match and a similar folder that must stay protected. For changes to the move logic, also test a folder that changes after the scan.

```sh
env -u THOROUGHLY_TRASH_TEST -u THOROUGHLY_ACTIVITY_TEST -u THOROUGHLY_SYNTHETIC_AFM \
  swift test --package-path Packages/ThoroughlyCore -c release
```

Use the [validation guide](docs/agent/validation.md) for Xcode tests and the [isolated fixture](TestSupport/Fixtures/README.md) for UI testing. Leave `THOROUGHLY_TRASH_TEST`, `THOROUGHLY_ACTIVITY_TEST` and `THOROUGHLY_SYNTHETIC_AFM` unset for ordinary runs. Never include unredacted logs, signing overrides or receipts in a pull request.

For a fixed scan workload, run `swift test --package-path Packages/ThoroughlyCore -c release --filter largeTreeCancellationAndFreshScan`. The test cancels a scan at the ninth folder, then scans 8,192 generated files. It reports cancellation latency, scan time, main-actor scheduling gaps and process peak memory. Run it alone for a process-level measurement. These numbers do not measure window rendering or establish a speed improvement.

<details>
<summary>Optional integration test using the real macOS Trash</summary>

This test creates a uniquely named disposable fixture, moves it to the current user’s Trash, verifies its contents and restores it. Run it separately when testing Trash behavior.

```sh
env -u THOROUGHLY_ACTIVITY_TEST -u THOROUGHLY_SYNTHETIC_AFM THOROUGHLY_TRASH_TEST=1 \
  swift test --package-path Packages/ThoroughlyCore -c release --filter trashAndRestoreDisposableFixture
```

</details>

## Before sharing a patch

Use your GitHub noreply address to keep your personal email out of commit history. Copy the exact address from [GitHub email settings](https://github.com/settings/emails). In your clone, replace the placeholder below and check both identities before committing.

```sh
git config --local user.email "YOUR_GITHUB_NOREPLY_ADDRESS"
git var GIT_AUTHOR_IDENT
git var GIT_COMMITTER_IDENT
```

Changing the setting only affects future commits. Before pushing, inspect every commit on your branch with `git log --format=fuller origin/main..HEAD` if `origin/main` is your up-to-date base. Check author and committer addresses, messages and trailers. Keep the output private.

Review `git status --short`, `git diff --cached` and `git diff --cached --check` locally. Ignore rules cannot protect already tracked files. Check new files and image metadata too. If a private file or credential entered a commit, stop before pushing and follow the [private reporting guide](SECURITY.md).

## Open a pull request

Open a pull request against `main` from a topic branch. Describe the change, how you tested it and any checks you skipped. Use generated examples and redact personal information.

Follow the [branch and commit conventions](docs/agent/shipping.md#branches-and-commits). Use the same format for the [PR title](docs/agent/shipping.md#pull-request-titles), for example `fix(review): restore focus after cancellation 🐈`. Check it locally with `python3 Scripts/check_pr_title.py "$title"` and confirm GitHub saved the exact title.

- **Waiting for approval?** A maintainer must approve workflow runs for all outside contributors submitting from forks. You can wait for review without pushing another commit.
- **Ready to merge?** Keep your branch up to date with `main` and resolve review conversations. **Core tests and Direct build** must pass for changes to the app, Core package or tests, plugin JSON, build inputs or the [workflow](.github/workflows/ci.yml). Changes to the Direct release script, packaging tests, test plans and bundled notices also trigger this job. It runs the packaging tests and [rehearses the unsigned universal ZIP](docs/channels.md#rehearse-direct-packaging) on pull requests and pushes to `main`. Unrelated documentation and PR template changes still skip the Mac job.

Maintainers squash each pull request into one commit on `main`. Review the proposed commit title and message for private details before merging. Squashing cannot remove information already shared in a branch or pull request.
