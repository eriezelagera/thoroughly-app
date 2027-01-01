# Isolated macOS checks

Run from the repository root. The scripts copy selected inputs to a unique ignored directory. They never patch the working app. Keep the activity, Trash and on-device model opt-ins unset during routine checks. Keep fixture screenshots, logs and test results private. Do not scan a real home.

The bindings suite also renders the native review content in a narrow dark window and a wide light window. Inspect the PNG attachments in the result bundle. It checks the mixed and disabled group controls without changing the system appearance. Speech and keyboard routing require separate live checks. In the running Safari fixture, switch to By Type and press Command-F without clicking Search. Type “header” and verify that the footer still reports both selected files with one hidden.

## Review and recovery

### Optional on-device AI

The fixture replaces the app preference domain and provider. The unhosted bindings suite checks stale replies, timeouts, model failures, opt-out, restart and Paper Studio authority with AI on and off. The Fixture plan includes `ResultExplanationUITests` for disclosure, source, accessible annotation, disable and unavailable states. Check spoken VoiceOver separately.

`GeneratedExplainUITests` sends synthetic Safari and Paper Studio replies through the normal validator. It checks corrected punctuation, offline text after a mismatched reply, and cancellation followed by a late answer and an explicit retry. Run these with the isolated Fixture plan. Keep all live opt-ins unset.

The Core test `AppleInsightTests` stays disabled by default. For an explicitly approved on-device run only, scope `THOROUGHLY_SYNTHETIC_AFM=I_AGREE_SYNTHETIC_ONLY` to a single Swift test invocation with `--filter AppleInsightTests`. Use a compatible Mac with its existing settings and no user data. Expect a generated Safari image summary and six observations on generated Paper Studio folders, including generated preview prose, uncertainty on Recovery and Staging and no tools. Record unavailable and failed cases separately. Do not change Apple Intelligence settings or the app’s consent for this check.

Use `TestSupport/Fixtures/build-empty.command --bindings` for an unhosted native XCTest result bundle. It builds the same ReviewModel, selection, inspection coordinator and confirmation view against a private scanner, picker and recording adapter. It never opens the system chooser. The optional second argument is a fresh absolute result path.

```sh
app="$(TestSupport/Fixtures/build-empty.command)"
open -n "$app"
```

Verify the fixture identity `local.thoroughly.EmptyFixture`. Choose **Scan My Mac** for an empty list and disabled Review. Use separate launches with `--partial` for incomplete coverage and `--combined` for synthetic cache and leftover sections.

```sh
open -n "$app" --args --journal "$(uuidgen)" --rows
# Quit the rows fixture before launching the interrupted batch.
id="$(uuidgen)"
open -n "$app" --args --journal "$id" --seed-recovery
# After closing the seeded window, reopen without reseeding.
open -n "$app" --args --journal "$id"
```

In the rows scenario verify the protected row, select both eligible rows, cancel confirmation, then confirm the two synthetic paths. Expect one simulated move and one skip. In recovery expect moved, unconfirmed and pending rows across relaunch. Explicitly dismiss and relaunch with the same ID to verify absence. Never repeat the seed on restart.

Run `TestSupport/Fixtures/build-empty.command --check` to persist, reopen and dismiss the synthetic batches without a GUI. Use `TestSupport/Fixtures/build-empty.command --compile` for a build-only check. Run `TestSupport/Fixtures/build-empty.command --test` for the isolated Fixture plan on an authorized local UI test host. An optional second argument sets a fresh absolute result bundle path. Stop if automation is unavailable. The normal project skips fixture UI tests. Never grant extra privileges to make a test pass.

## Grouped review

### Offline discovery

The isolated Fixture plan runs `DiscoveryUITests` with a fresh journal UUID and `--discovery`. Choose **Discover App…** in Cleaning Plugins. The fixture supplies a generated Paper Studio installation, fixed clock, sparse files, isolated registry and synthetic registration. It never opens an OS picker. The normal UI target skips this test. The cold launch uses the same UUID and resolves saved rules against the generated cache. Verify both matching filenames, empty cleanup selection and disabled Review. The 1,100 MB figure measures file lengths. Allocated space can be much smaller.

### Existing review scenarios

For static rule details launch the isolated app with a fresh journal UUID and `--catalog`. Scan, expand uv and Cached resources, then open Details. The generated row uses the packaged declaration under a fictional home. Verify the version, folder, purpose, effect, original note and lock. Close Details and check that Review remains disabled.

Use the generated fixture app above. Quit it between scenarios and pass a new journal UUID first. All Safari paths and outcomes are synthetic. Never point the harness at a real cache.

```sh
open -n "$app" --args --journal "$(uuidgen)" --safari
```

Expand Safari, Website Cache and Images. Select the 84 MB and 20 MB rows. Switch to By Type and search for header. Check 104 MB selected and one hidden target. Confirm that Review shows both exact paths and omits the 56 MB sibling. Cancel and rescan for an empty selection. Add `--replaced` to simulate a stale first file. The Core replacement test exercises a real generated replacement and checks the adapter calls separately.

The `--busy` scenario becomes idle after rescan. The `--access` scenario uses an isolated generated folder. Add `--wrong`, `--cancel`, `--deny` or `--loss` for a wrong scope, cancellation, refusal or loss at dispatch. These scenarios are simulations. The normal app contains none of these flags.

For `--access --revoke`, the isolated app adds **Replace generated Preview** beneath the unchanged confirmation sheet. Open review first. The app retains the original directory under a different name and checks that a new directory at the same path has a distinct identity. Confirm only after **Preview identity changed** appears. Expect an access warning and no receipt. The UI runner never writes into the app’s sample. This exercises a changed directory during review. Actual macOS permission revocation needs separate evidence.

For a live Finder check use a new journal UUID and `--access` alone. Scan, expand Demo and Images, then open the Preview details. Verify the displayed path names the generated `access-recovery-<UUID>/Preview` next to the test app before choosing **Show in Finder**. Verify that exact folder is selected and close only the newly opened Finder window. Do not inspect any other Finder location or request a grant.

## Sandbox feasibility

Run `TestSupport/Fixtures/build-probes.command` once on a standard account. It builds alternate entry points under local test identities. Each observes the same generated sample without requesting a grant. The activity check is ephemeral and prints no process details. A computed catalog prefix is independent of readability. The Direct harness separately tests simulated denied and stale scope decisions, balanced release, missing children and changed identities. This does not establish OS grant behavior.

For a manual check use `open -n "$app" --args --fixture "$sample"` with the **Manual probe** and **Generated sample** values printed by that command. Only a person may use the chooser. Cancel to check denial. In a separate voluntary run choose only the generated Grant folder, quit and reopen with the same sample. Check saved access once. A stale, revoked, moved or partially unreadable grant must yield Access needed. Do not retry a denied grant. No test phase authorizes closing other apps or changing system privacy settings.

Probes are disposable. Synthetic receipts and test bookmark data stay local to the sample or test container. Never attach those artifacts to an issue.

## Cleaning Plugins

The isolated app replaces PluginHost with a generated installation and private registry beside the test product. For a manual run pass a fresh `--journal` UUID and `--plugins`. Open Cleaning Plugins, choose Add Plugin, Use Example and Choose App. The fixture supplies its own app and single old page.heic without a system picker. Switch to YAML and back, test and save. Relaunch with the same arguments, edit and retest, disable, then remove only the configuration. PluginManagerUITests compares the generated sample before and after. The separate unhosted binding tests exercise invalid YAML, stale preview and confirmation, and render the native editor. They do not establish live window routing or system picker behavior.

## Community Browse

The isolated Fixture plan includes `BrowseUITests`. Use a fresh journal UUID with `--plugins --community`. It generates a temporary key, keeps only its public half and serves a signed Paper Studio sample in memory. No remote request or production trust key is used. Allow checks, check once, View and choose the generated app. Add, check again, inspect the additional PNG extension, cancel and reopen before applying. Relaunch with the same UUID and `--offline` to check the previous approval and local rollback after a simulated connection failure. Never point this run at a real registry or app.
