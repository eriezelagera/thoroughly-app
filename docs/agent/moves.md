# Folder move contract

The native ReviewModel owns a single generation of Core SelectionState. App, type and location groups are projections. The mixed checkbox uses NSButton for its native accessibility value. A displayed child never creates a target. Confirmation consumes the current SelectionPlan once and passes its exact entries to `Review.moveToTrash`. Stop cancels remaining work. A cancellation cannot undo a dispatch already in progress. The app rejects privileged launches.

The only folder chooser is NSOpenPanel, opened by an explicit action. A session scope ends on context change or release. A granted inspection narrows the visible scan to the captured folder while retaining the resolver’s vetoes. A changed grant invalidates review. The dispatch coordinator still rechecks each item independently and never opens a panel.

For a local Direct rollback, close the app and build with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) LEGACY_REVIEW` in the ignored Config/Local.xcconfig. Preserve existing local overrides. This selects Dashboard at launch, retains the same receipt and never resumes a plan. The Store preview stays locked.

## Before each move

- `TrashCoordinator.run` serializes the full batch under the journal lock. It rejects duplicate paths and returns an outstanding receipt without dispatch. `dispatch` obtains current rules for that target and exact path bytes. Never take authority from a journal or from a drop.
- `Activity.current` uses fixed ps and lsof invocations. CLI process names and paths of open descendants are separate signals. Incomplete output, including lsof error fields despite a successful exit, disables moves. The coordinator repeats rule and activity checks after traversal and checks the entire tree again to catch nested changes during those probes. No probe output is logged.
- `Review.inspect` and `authorize` share the same eligibility checks. `PathSafety` descends using no-follow descriptors and hashes sorted paths and metadata. Links, packages, shared grants, device changes, unreadable entries and excessive depth fail closed. Discovery in Catalog and Leftovers checks physical spelling separately. Directory identity and final version are rechecked before dispatch.
- The old batch snapshot and separate checkedMove path are retired. The only production adapter uses FileManager. A process can start or a path can change after validation. The URL-based Trash call cannot guarantee atomic comparison and mutation.

## After a confirmation

`MoveJournal` holds an exclusive lock on an owner-only directory while writing a 0600 receipt. Each write flushes a sibling file before atomic rename. The lock holder checks the last committed identity and bytes before dispatch, replacement and dismissal. First installation uses exclusive rename. Comparison and replacement remain separate operations against other processes that ignore the lock. Every lock acquisition checks for an interrupted write in the reserved staging slot. Only an incomplete, marked, owner-only regular file with one link and a matching descriptor can be reclaimed during recovery. Complete staged records are preserved for manual review. Failed writes clean up only their own descriptor. Unrecognized files block mutation. A valid committed receipt remains readable. If the app stopped before it could mark its new staging file, quit all copies and preserve the obstruction under another name in Finder. Never discard a committed receipt to unblock staging. A format-specific filename and SHA-256 checksum catch incompatible or damaged records. This is corruption detection, not authentication against another program running as the user.

Persist all pending rows first and each attempting row before dispatch. Persist moved with the actual returned URL, skipped with a pre-dispatch reason or uncertain for ambiguous OS outcomes. Stop on a write failure. After interruption, treat attempting as uncertain and never replay. Direct reads its existing journal in place. The sandbox preview never adopts or supersedes it. Do not replace an unreadable receipt or discard it during rollback.

`ReceiptView` offers manual Finder guidance and explicit dismissal. `Review.recover` and `dismiss` use the same lock and verify receipt identity on removal. Do not programmatically restore over a recreated path.

## Proof

Run the [ordinary checks](validation.md), [isolated recovery UI](../../TestSupport/Fixtures/README.md) and, with separate approval, the [generated Trash test](../../CONTRIBUTING.md). The optional native activity test below requires separate approval to inspect process and open-file metadata on the local Mac. It observes the two generated processes through the system probes and checks the complete result independently. A positive match in a filtered test snapshot never grants production authority.

```sh
env -u THOROUGHLY_TRASH_TEST -u THOROUGHLY_SYNTHETIC_AFM THOROUGHLY_ACTIVITY_TEST=1 swift test --package-path Packages/ThoroughlyCore -c release --filter nativeProbeFindsGeneratedOpenHandleAndCLI
```

## One inventory per request

A scan owns one request ID, trigger, time and native policy revision. Both browsing modes use RuleResolver. To catch cross-mode links, an explicit scan checks built-in paths and entry metadata at the supported Library roots, bundle cache version directories and JetBrains selectors. It does not open preference contents or descend into other app data to resolve a link. Air's parent restriction also applies to individual Air caches. EligibilityPolicy indexes overlapping scopes at scan time and on both coordinator checks. A canonical alias may veto a target but cannot supply its path. An unreadable alias inventory locks the candidate set because a hidden link could point outside the denied folder. A cache extension alone never qualifies a file. Unknown payloads, uncertain process evidence, policy conflicts and incomplete traversal stay locked. The 30-day and 72-hour floors include equality.

Discovery charges registrations, running observations and directory entries before sorting, with a 100,000-entry budget and a depth limit of 32 for inspection. Optional absent tools are ordinary. Denials and unavailable locations produce partial coverage and prevent aggregate selection. Superseded scans return no rows. ScanSnapshot pages and groups share a volume and file-number index. The first matching row accounts for allocated blocks once. Repeated paths and hard links cannot create extra eligible bytes. Estimates cannot predict the effect of APFS sharing.

The Dashboard freezes a SelectionPlan when opening confirmation, checks its ID and generation and consumes it before starting the worker. Each eligible production unit remains a whole folder. Only SelectionPlanTests supplies independent file rules to a disposable host and simulated destination. A real file pattern needs separate app-version evidence before activation. No picker, elevated access or new move adapter is part of this phase.
