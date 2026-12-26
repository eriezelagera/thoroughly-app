# Planning and ownership

Name the user-visible outcome, active phase and stopping point. Stay in the existing primary checkout unless the original scope explicitly authorizes another worktree. Inspect branch, base, HEAD and dirty paths first. Preserve user changes. Never clean, stash, reset or rewrite history to manufacture a baseline.

## Follow the decision

| Behavior | Current starting point | Consumers and proof |
| --- | --- | --- |
| Allowed locations and drop filtering | `Catalog.rules`, `Rule.matches` | Dashboard filters and allowlist fixtures |
| Stale or missing applications | `AppInventory`, `Leftovers.rules` | Review scan and fresh candidate membership, LeftoversTests |
| Inspection, activity and Trash | `Activity.current`, `Review.inspect`, `TrashCoordinator.run`, `PathSafety`, `MoveJournal` | [Move contract](moves.md), confirmation and receipt |
| Native window | `ThoroughlyApp` and Features/Review (`ReviewWindow`, `ReviewModel`, `FindingRow`, `FindingInspector`) | Xcode scheme, packaged app and macOS window checks |
| Selection | Core `SelectionState` projects units and `SelectionPlan` freezes intent | `ConfirmationSheet`, receipt and isolated binding tests |
| Folder inspection | Core `InspectionTarget`, UI `FolderAccessCoordinator` and `FolderPicker` | Explicit read scope, same-folder rescan, no persistent grant |
| Packaging | Thoroughly.xcodeproj, Packages/ThoroughlyCore/Package.swift, Build.command, Config/Info.plist | Built bundle, icon, signature, launch |

## Bounded execution

For Medium or higher risk, open the [checkpoint](session-continuity.md) first. Record authority, inputs, outputs, consumers, invariants, illegal states, transitions, commit point, cancellation, retry, stale events, recovery, compatibility, explicit exclusions, proof and rollback. Include known facts, unknowns and observation that would settle each. Resolve design blockers before edits. Stop discovery once the owner, adjacent failure and proof route are clear. After two different failed hypotheses reassess the approach.

Use one primary, no parallel builders by default. Select local macOS when proof depends on Xcode, filesystem semantics, signing, permissions, models or visual state. Static analysis may run elsewhere. Record Cloud suitability. Use standard scope for a local change, complex for cross-feature work and consequential for authority, recovery and concurrency. Default recommendation for these phases is GPT-6.2 Sol Medium. Record actual eligibility independently. Escalate unresolved consequential decisions to the authorized route or mark them blocked. Never silently switch or downgrade.

Keep each independently reviewable behavior together with its regression tests and documentation. Work one checkpoint at a time. Count additions plus deletions in production code and runtime configuration, including new files. Report N/500 for size awareness only. Keep native controls accessible, localized and keyboard usable. Document meaningful changes to source files, types and methods. Record why a bridge or dependency is necessary.
