# Validation and independent review

## Severity gates

| Risk | Examples | Before edits | Final diff |
| --- | --- | --- | --- |
| Low | Isolated prose | Narrow inspection | Primary |
| Medium | Local logic or guards | Primary | Primary |
| High | Authority, persistence, concurrency or harness | Primary, plus independent if material uncertainty remains | Primary and independent |
| Very High | UX, assets, breaking change or core rewrite | Confirmed direction, primary and independent | Primary and independent |

For Very High changes record affected users, data, compatibility alternative and reversal. Preserve compatible behavior unless the user chose otherwise. Do not backdate a missed review. If a required gate was missed, stop dependent work and review the pinned pre-edit state and current diff separately. Obtain a disposition before continuing.

Primary review uses thoroughly-risk-review. Each mandatory independent gate requires a fresh read-only priority reviewer, scoped to one artifact. Provide a neutral packet with the contract, pinned files and revision, exclusions, test evidence, uncertainties and a 600-word findings budget. Do not send primary reasoning or reuse an earlier verdict. Record the response immediately in the [private checkpoint](session-continuity.md).

### Independent review evidence

For each new review, verify and record all of the following.

- A fresh context with no inherited conversation, a unique reviewer identity and dispatch through the registered [priority-reviewer role](../../.codex/agents/priority-reviewer.toml). Verify that the live role uses GPT-6.2 Sol High. A role file alone does not establish the active registration.
- Read-only enforcement covering every reviewer operation on the artifact, including startup reads. Record tool access, the isolation boundary and observed enforcement such as a denied cache write. Role instructions alone cannot establish isolation.
- The exact revision and scope. For a diff, pin both revisions or the base and exact uncommitted patch. Have the reviewer independently reproduce the SHA-256 digest of the reviewed inputs or binary diff.
- Actual runtime model and effort when independently observable. For a fresh in-chat reviewer meeting every requirement above, record unavailable runtime fields as **unverified**. Those fields alone may remain unavailable. A known mismatch, missing required evidence or unavailable mandatory route blocks the gate.

GPT-6.2 Sol High applies to independent reviews only. Keep implementation with the primary agent and retain the [primary recommendation](planning.md). Use subagents only for independent review.

This rule applies prospectively. Preserve prior receipts and use the separate recovery reviews above for missing gates. Recheck changed artifacts before accepting them. A static review cannot establish runtime proof.

P0 severity means immediate harm such as moving unapproved user data. P1 means consequential broken behavior or a material risk such as a missing protection. Check administrator-free operation, target identity, stale approval, evidence loss, duplicate moves, privacy and recovery. Fix substantiated findings and refresh affected checks and reviews before release.

## Reproduce the baseline

Use a standard macOS account and a local Swift 6 toolchain with Xcode. Run from the repository root. No device, cloud account or administrator access is needed. Follow [tool routing](tool-routing.md) when using an agent.

```sh
swift package --package-path Packages/ThoroughlyCore describe
env -u THOROUGHLY_TRASH_TEST -u THOROUGHLY_ACTIVITY_TEST -u THOROUGHLY_SYNTHETIC_AFM swift test --package-path Packages/ThoroughlyCore -c release
./Build.command --build-only
plutil -lint dist/Thoroughly.app/Contents/Info.plist
codesign --verify --strict dist/Thoroughly.app
codesign -d --entitlements - dist/Thoroughly.app
```

Inspect the executable name, bundle ID, minimum version, resources and icon. Confirm the 10 expected 1x/2x icon representations. Launch the packaged app without scanning the real home directory. For the adjacent empty state use [the isolated fixture](../../Tests/Fixtures/README.md). Do not enable the opt-in Trash test in routine checks.

Use a fresh directory for the native scheme and result bundle. Verify the current scheme and macOS destination before testing. Run the example in a native terminal and confirm the architecture matches the listed destination.

```sh
xcodebuild -list -project Thoroughly.xcodeproj -json
xcodebuild -showdestinations -project Thoroughly.xcodeproj -scheme Thoroughly
destination="platform=macOS,arch=$(uname -m)"
proof="$(mktemp -d)"
(cd Packages/ThoroughlyCore && env -u THOROUGHLY_TRASH_TEST -u THOROUGHLY_ACTIVITY_TEST -u THOROUGHLY_SYNTHETIC_AFM xcodebuild test -scheme ThoroughlyCore-Package \
  -destination "$destination" -derivedDataPath "$proof/DerivedData" \
  -resultBundlePath "$proof/Core.xcresult")
xcodebuild test -project Thoroughly.xcodeproj -scheme Thoroughly -testPlan Thoroughly \
  -destination "$destination" -derivedDataPath "$proof/App" \
  -resultBundlePath "$proof/App.xcresult"
xcrun xcresulttool get test-results summary --path "$proof/App.xcresult"
xcrun xcresulttool get test-results summary --path "$proof/Core.xcresult"
```

Record the real Swift Testing counts and skip reasons. Require a completed, readable, nonempty result bundle for Xcode claims. Capture native app identity, OS, window class, steps, expected vs observed state and a private screenshot for visible work. Test a neighboring state. A fixture demonstrates presentation only.

## Proof levels

Start with a failing regression where practical. Test pure decisions, then inject time or identifiers, then test normalized filesystem and framework outcomes. Use native integration when the OS behavior itself matters. Keep the lanes separate. Include at least one adjacent invariant and interruption, denial, retry or stale-result cases where relevant. No generic success count proves a real Trash move, model inference or permission flow.

Use generated temporary folders. Keep tests independent of the user's caches and projects. Never direct a manual scan or move at real data as part of routine validation. Inspect new and untracked files as well as staged and unstaged diffs. Refresh impacted evidence after any relevant change. Report blocked lanes precisely.

## Deferred review checks

Record the supported whole-folder workflow and outstanding evidence in each review handoff. Both checks below remain deferred. Neither counts as passed or authorizes release or further work.

- **Spoken VoiceOver.** Keep native labels, keyboard navigation and automated checks for mixed, selected, unchecked and disabled controls. Reopen with a live VoiceOver walkthrough of the generated review, including grouping, hidden selection, confirmation and cancellation. Record the spoken states and focus order before claiming speech support has been verified.
- **Production individual-file removal.** Keep production units whole-folder only. Showing a child or matching it in search cannot select the parent or enable a file move. Keep the generated three-file test, untouched sibling, replacement and atomic-folder rejection checks. Reopen only with separately authorized, app-version-specific evidence that removing one file leaves related files and references usable. Require native eligibility and fresh dispatch checks, cancellation, recovery and independent review before enabling a production pattern.

The [isolated fixture](../../Tests/Fixtures/README.md) can verify changed filesystem identity and presentation. Real OS revocation, permission loss and distribution behavior remain separate proof obligations.
