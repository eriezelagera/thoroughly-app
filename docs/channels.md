# Local builds and recovery

| Capability | Thoroughly (Direct) | Thoroughly-Store (AppStore) |
| --- | --- | --- |
| Identity | com.prgrnnr.Thoroughly | com.prgrnnr.Thoroughly.Feasibility |
| Local signing | Ad hoc, no team | Ad hoc, no team |
| File access | Ordinary account, subject to macOS controls | App Sandbox, user-selected read-only and app-scoped bookmark entitlements |
| Scan and move | Existing Core checks and explicit review | Disabled, including after a grant |
| Recovery | Original private journal in place | No adoption, transfer, migration or replay |
| Rules | Native catalog and local personal scan rules | Bundled reviewed descriptions only |
| Updates | No in-app updater | Store-managed if ever released, remote rules disabled |
| Distribution | Pending Developer ID and notarization | Pending feasibility, policy and review |

The shared schemes build one application target. Local overrides in Config/Local.xcconfig are optional and ignored. Never commit a team, certificate or signing secret. Local signing and debugger entitlements do not demonstrate release signing.

## Why the preview stays locked

Catalog, Leftovers and RuleResolver default to the process home. A sandbox home may point inside the container. A computed rule path proves no access. PathSafety opens every component from the filesystem root. A read grant on one folder cannot establish that its ancestors are reachable, that other processes are visible to Activity or that a move is safe. Keep Protected, Access needed and In use independent. See [Apple’s sandbox guidance](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox).

The [generated probe](../Tests/Fixtures/README.md) compares both configurations. The current sandbox could not traverse the external sample, establish activity coverage or load the synthetic Application Support journal with the existing verifier. A test-only descriptor walk starts at the selected root. It cannot authorize mutation. The preview has no live scan or cleanup path. Do not copy a receipt into a new container to work around failed verification.

Keep the Direct installation and its private journal. Reopen Direct for any unfinished receipt. Compare the original location and Trash manually before dismissal. Never replay. Follow the [recovery guide](recovery.md) for rollback. An older binary may ignore newer protection rules or be unable to read the registry. Keep moves blocked if the receipt or rules cannot be verified.

## Release gates

Review [Apple’s required reason categories](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons) against actual uses in each build. The manifest covers timestamps for display, private storage and selected files, disk space display and app-only UserDefaults access for Direct’s on-device AI consent preference. Audit Direct catalog paths outside the container separately before any store submission. Revalidate [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) sections 2.4.5, 2.5.2 and 4.7 as applicable. Never infer approval from a local build.

Managed build workspaces are review-only. RepeatReset workspaces are excluded. Recognized temporary layouts supply safety constraints only. Leftover discovery excludes the app vendor and identifiers containing `home` across vendors. Keep these exclusions and their negative tests together.

Before publication review test names, contributor identifiers, Git history and image metadata. Confirm rights to the approved icon, brand and third-party references separately. Include the [software license](../LICENSE) and applicable [third-party notices](../THIRD_PARTY_NOTICES.md) with distributions. Check the [branding terms](../BRANDING.md) separately. Publication still requires explicit approval.
