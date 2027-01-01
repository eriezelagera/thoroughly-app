# Mac builds, releases and recovery

| Capability | Thoroughly (Direct) | Thoroughly-Store (AppStore) |
| --- | --- | --- |
| Identity | com.prgrnnr.Thoroughly | com.prgrnnr.Thoroughly.Feasibility |
| Local signing | Ad hoc, no team | Ad hoc, no team |
| File access | Ordinary account, subject to macOS controls | App Sandbox, user-selected read-only and app-scoped bookmark entitlements |
| Scan and move | Existing Core checks and explicit review | Disabled, including after a grant |
| Recovery | Original private journal in place | No adoption, transfer, migration or replay |
| Rules | Native catalog and local personal scan rules | Bundled reviewed descriptions only |
| Updates | No in-app updater | Store-managed if ever released, remote rules disabled |
| Distribution | Official downloads use GitHub Releases after Developer ID signing and Apple notarization | Pending feasibility, policy and review |

The shared schemes build one application target. Local overrides in Config/Local.xcconfig are optional and ignored. Never commit a team, certificate or signing secret. Local signing and debugger entitlements do not demonstrate release signing.

## Install a Direct release

1. Choose a version on [GitHub Releases](https://github.com/eriezelagera/thoroughly-app/releases). Read its requirements and known limitations. If there are no app assets, [build locally](../README.md#build-from-source).
2. Download `Thoroughly-X.Y.Z-macOS-universal.zip` and its matching `.zip.sha256` file into the same folder. Keep the original filenames. In Terminal, change to that folder and replace `X.Y.Z` with the version number in this command.

   ```sh
   shasum -a 256 -c Thoroughly-X.Y.Z-macOS-universal.zip.sha256
   ```

3. Continue only if the ZIP reports `OK`. If you have a Direct build, resolve any outstanding [cleanup receipt](recovery.md) first. Quit the app, keep the previous build and back up compatible settings.
4. Double-click the ZIP in Finder and copy `Thoroughly.app` to `~/Applications`. Create that folder in your home directory if needed. Open the app normally. If macOS blocks it, stop and [report the problem privately](../SECURITY.md). Leave Gatekeeper enabled.

The checksum checks the downloaded bytes. macOS checks the developer signature and notarization. Neither step requires administrator access or Full Disk Access.

After installation, see [Inspect temporary files and package caches](usage.md) for a walkthrough of Direct’s inspection tools.

## Why the preview stays locked

Catalog, Leftovers and RuleResolver default to the process home. A sandbox home may point inside the container. A computed rule path proves no access. PathSafety opens every component from the filesystem root. A read grant on one folder cannot establish that its ancestors are reachable, that other processes are visible to Activity or that a move is safe. Keep Protected, Access needed and In use independent. See [Apple’s sandbox guidance](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox).

The [generated probe](../TestSupport/Fixtures/README.md) compares both configurations. The current sandbox could not traverse the external sample, establish activity coverage or load the synthetic Application Support journal with the existing verifier. A test-only descriptor walk starts at the selected root. It cannot authorize mutation. The preview has no live scan or cleanup path. Do not copy a receipt into a new container to work around failed verification.

Keep the Direct installation and its private journal. Reopen Direct for any unfinished receipt. Compare the original location and Trash manually before dismissal. Never replay. Follow the [recovery guide](recovery.md) for rollback. An older binary may ignore newer protection rules or be unable to read the registry. Keep moves blocked if the receipt or rules cannot be verified.

## Rehearse Direct packaging

Run these checks as an ordinary user from the root of a trusted, reviewed commit on a Mac with Xcode selected. No Apple account or signing identity is needed.

```sh
/usr/bin/python3 -I -B -m unittest discover -s Scripts/Tests/DirectRelease -p 'test_*.py' -v
/usr/bin/python3 -I -B Scripts/direct_release.py
```

The first command tests the packaging checks with generated inputs. The second builds from the current Git commit in a temporary directory. It compares each selected input with the checkout and stops on missing files, edits or links. Untracked files and local signing overrides stay out of the build. If a required resource such as the [prompt file](../Packages/ThoroughlyCore/Sources/ThoroughlyCore/Intelligence/Prompts/v1.json) is missing from the commit, rerun from a reviewed revision that includes it.

The [rehearsal configuration](../Config/Distribution/DirectRehearsal.xcconfig) disables Xcode and linker signing for this build only. The verifier checks both architecture slices for signatures, coverage instrumentation and the deployment target. It checks the app identity, icons, privacy declarations, catalog, prompts and notices, then extracts the ZIP and compares the complete file inventory and contents.

The app and ZIP are discarded. The report includes the commit, version and build.
Its SHA-256 identifies only that unsigned ZIP. Never launch, sign or distribute the
rehearsal output. Use the release gates below for a separate distribution build.

## Release gates

### Choose the Direct version

For planning, start with local stable tags. Before preparing a download, confirm the latest stable [GitHub Release](https://github.com/eriezelagera/thoroughly-app/releases) for the release line. Exclude drafts and prereleases. Resolve its remote tag to the shipped commit and compare that revision with the proposed changes and `Config/Info.plist`. Resolve conflicting or missing release evidence before publishing.

Choose the largest change since that release. For example, after `1.0.0`, a compatible rule correction can ship as `1.0.1`. Adding bundled plugins alongside that fix warrants `1.1.0`. Dropping support for existing v1 plugin files requires `2.0.0` and migration guidance. Track each [plugin version](../Plugins/README.md) separately.

Build from a reviewed `main` commit. Record its SHA, build number and ZIP checksum. If a candidate needs a Git reference, use an immutable tag such as `v1.0.1-rc.1` with separate approval. Keep the intended app version for a replacement, increment the build number and repeat affected checks. Reserve GitHub Releases for stable downloads, using the same `vX.Y.Z` for the title and tag.

### Build and verify

Check the **Core tests and Direct build** job on the exact public `main` commit.
Confirm that the Core tests, Direct build, packaging tests and unsigned rehearsal
all ran successfully. A green workflow with a skipped Mac job leaves this gate open.
Match the rehearsal report to the intended version and build in `Config/Info.plist`.

Use a clean checkout of the reviewed public commit. For Direct Release builds, pass `ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO` to `xcodebuild` so the settings also apply to package dependencies. An instrumented executable can overwrite `default.profraw` in its working directory. `Build.command` rejects LLVM profiling or coverage sections before staging the app.

Check both Apple silicon and Intel slices before signing a universal build. Test launch and normal quit in an empty writable directory and again with a generated `default.profraw` file. Verify that the first directory stays empty and the second file remains unchanged. Use disposable data only.

### Package and distribute

1. Match the version and build number to the reviewed commit and successful CI run. Keep signing credentials out of pull request workflows. Include the license, notices and artwork terms in the app.
2. Sign with Developer ID Application and Hardened Runtime. Verify the signature and entitlements, submit to Apple for notarization, inspect the result, then staple and validate the ticket on the app.
3. Package the stapled app in the universal ZIP and generate its SHA-256 file. Test the extracted app with Gatekeeper, a standard account, offline launch, upgrades and [recovery](recovery.md). A local ad hoc build cannot establish these results.
4. After release approval, tag the exact public commit as `vX.Y.Z` and attach the verified ZIP and checksum to the matching GitHub Release. Verify the published tag and downloads independently. Use a new version for corrections.

### Check the signing identity and notarization profile

Use the approved certificate fingerprint (40 uppercase hexadecimal digits) and
team ID (ten characters) for this read-only check on the release Mac.

```sh
/usr/bin/python3 -I -B Scripts/direct_release.py --check-identity "$leaf" "$team"
```

The check looks up a valid signing identity and verifies the public certificate
chain locally against Apple system roots. It checks both Developer ID markers and
the team. It cannot prove permission to use the private key or current online
revocation status. Stop if the identity or a required certificate is unavailable.

In Keychain Access, look for `com.apple.gke.notary.tool` in iCloud or Local Items.
Confirm the profile label with the person who configured it. Never reveal or copy
the password. See [Apple's notarytool guidance](https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool).
With permission to contact Apple, check the existing profile privately. This
queries submission history and discards the response without uploading a file.

```sh
xcrun notarytool history --keychain-profile "$profile" --no-progress --output-format json >/dev/null
```

Require a successful exit and confirm that the profile belongs to the approved team.
Keep diagnostics private. If the profile is missing or authentication fails, stop
and arrange credential setup separately. Never put release credentials in CI.

### Local distribution stages

Use the two explicit stages below only on a trusted Mac after the corresponding approval.
The default no-argument rehearsal stays disposable. Never sign its output or the local
`dist` build. Neither distribution command submits a file to Apple or publishes a release.

1. Review the script and match the clean public commit to successful CI. Record the full
   commit ID, bundle version and build, approved team ID and the **certificate** fingerprint
   of the valid Developer ID Application identity in a private release record. Check that
   the Mac can access the corresponding private key. Keep credentials out of Git, logs
   and shell arguments. Use an existing empty, user-owned folder outside the checkout
   with mode 0700, no links, no shared writers and a physical absolute path. The
   directory checks reject inherited ACL grants and unsafe parent directories. Keep this
   folder and the release record under separate private custody.
2. After **signing approval**, supply that reviewed commit, the 40 uppercase hex digits
   of the leaf certificate fingerprint, the ten-character team ID and the private folder.
   This builds again, stages the notices and uses the signing key and Apple timestamp service.

   ```sh
   /usr/bin/python3 -I -B Scripts/direct_release.py --sign-submission \
     "$revision" "$leaf" "$team" "$folder"
   ```

   Save the printed `signed_payload` and `zip_sha256` independently. The first binds the
   revision and every signed file except the future ticket. Check the second against
   `Submission/Submission.zip` immediately before submission. Preserve that original
   ZIP alongside the app through final packaging. Keep the retained
   `Submission/Thoroughly.app` unchanged except for stapling. Check both architectures,
   launch and quit, coverage-file safety and recovery before advancing.
3. After **upload approval**, submit only that verified submission ZIP with
   [Apple's notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/)
   using the approved Keychain profile. Record the submission ID privately, require
   acceptance and inspect the log for that submission. Match the log's job ID and
   archive SHA-256 to the saved submission ID and `zip_sha256`. Review any issues.
   Staple the ticket to the retained app and validate it. Stop on a mismatch,
   rejection, missing ticket or uncertain result.
4. After approval to package, use the original inputs and the independently saved
   `signed_payload` value. Never derive a replacement value from the app awaiting review.

   ```sh
   /usr/bin/python3 -I -B Scripts/direct_release.py --package-stapled \
     "$revision" "$leaf" "$team" "$folder" "$signed_payload"
   ```

   The script compares the signed files with the retained submission ZIP, allowing
   only the ticket to be added. It checks the signature and ticket again after
   extraction. Keep the ZIP and checksum together in `Distribution`.
   Recheck the checksum before testing and before
   delivery. Complete the standard-account, Gatekeeper, offline, upgrade and recovery
   gates above, including denied, busy and protected targets with generated data.
   A successful local run still reports `distribution_ready=false` pending external review.

The signing tool works on a separate private copy, then compares the signed files
after transfer. On failure, preserve any private `.pending-*` output and the
corresponding `DirectSign-*` temporary directory for reconciliation. Never submit
partial outputs or overwrite earlier attempts. Use a fresh private folder for a new
candidate. Keep the last working build, journal and protection rules available for
[recovery](recovery.md). A source rollback cannot reverse a move to Trash.

### Privacy and rights

Review [Apple’s required reason categories](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons) against actual uses in each build. The manifest covers timestamps for display, private storage and selected files, disk space display and app-only UserDefaults access. Direct uses preferences for review exclusions, keyboard shortcuts and on-device AI consent. Audit Direct catalog paths outside the container separately before any store submission. Revalidate [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) sections 2.4.5, 2.5.2 and 4.7 as applicable. Never infer approval from a local build.

Managed build workspaces are review-only. RepeatReset workspaces are excluded. Recognized temporary layouts supply safety constraints only. Leftover discovery excludes the app vendor and identifiers containing `home` across vendors. Keep these exclusions and their negative tests together.

Before publication review test names, contributor identifiers, Git history and image metadata. Confirm rights to the approved icon, brand and third-party references separately. Include the [software license](../LICENSE) and applicable [third-party notices](../THIRD_PARTY_NOTICES.md) with distributions. Check the [branding terms](../BRANDING.md) separately. Publication still requires explicit approval.
