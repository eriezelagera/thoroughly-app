# Plugin contracts

## Personal rule contract v1

Start with [Paper Studio](templates/personal.json). The Direct app also accepts local standard plugins. The sample needs a matching installed app. Optional on-device tasks require separate consent. [Community templates](CONTRIBUTING.md) can be prepared offline. Online distribution is disabled.

[The schema](schema/v1.json) describes the JSON structure. Core’s `PluginValidator.personal` is authoritative. A caller keeps the original bytes inactive on failure and shows the returned field and reason. No activation occurs while decoding. The [negative corpus](fixtures/) covers unsupported versions, claimed provenance, escaped duplicate keys and traversal. Run `swift test --package-path Packages/ThoroughlyCore --filter PluginContractTests` from the repository root.

## Bundled plugin schema v3

[Version 3](schema/v3.json) describes one plugin in the [bundled catalog](../Packages/ThoroughlyCore/Sources/ThoroughlyCore/Plugins/builtin/catalog.json). The original 17 fixed rules and one dynamic workspace rule retain their registry identities. New manager rules start disabled. Personal JSON, YAML and community readers retain their v1 contracts. The v2 schema and fixtures document the previous bundled format. Neither v2 nor v3 is importable.

| Plugin | Offline discovery | Native boundary |
| --- | --- | --- |
| npm, npx, pip, Gradle | Literal children of the npm, user or Gradle cache | No executable lookup. The host matches version directories using reviewed child names. |
| Homebrew, uv | Existing default folders only | Core supports confirmed inspection of default locations and a uv size estimate. Scans never invoke either tool. uv stays review-only. |
| Steam, JetBrains Air, Codex | Exact cache subfolders | Separate native profiles for web and other cached data. |
| Xcode | Three fixed compiler caches under DerivedData | Tombstones and build workspaces remain inspection-only. Shared temporary paths can only block a move. |
| MobileBuildMCP | Index and compiler folders under validated workspaces | Inspection only. Disabling the plugin hides results and retains conflicts with other rules. |

MobileBuildMCP discovery starts under `~/Library/Developer/MobileBuildMCP/workspaces`. It checks legacy build roots and the [2.7.1 DerivedData layout](https://github.com/getsentry/MobileBuildMCP/blob/v2.7.1/src/utils/derived-data-path.ts), including one level of project directories. The native adapter checks build markers and limits results to `Index.noindex`, `ModuleCache.noindex`, `SDKExplicitPrecompiledModules`, `SDKStatCaches.noindex` and `CompilationCache.noindex`. It never follows a custom build path. A workspace match cannot establish whether a build has finished.

### Add a reviewed package manager

Start with the [synthetic manager](fixtures/v3/manager.json). The host reads only the installed bundle. Personal plugins, clones, remote catalogs and folder grants cannot supply this configuration. An addition requires a reviewed build. There is no runtime installation or execution of new manager tools.

1. Append one document to `plugins`. Keep the original ordered declarations and approvals intact. Use a unique tool, owner and rule ID. Use the current catalog version and host floor. Choose `review` as the disposition. The original `legacyFolder` disposition is reserved for previously approved rules.
2. Declare one exact directory under `~/Library/<tool>/` with a cache, store or packages subtree. The host never searches the user's environment for overrides. Describe required top-level directories with the buckets profile, optional literal marker and allowed root files. For each directory, declare one to eight allowed file shapes in `objects`. Each has a lowercase hexadecimal subdirectory of `shardHex` characters and a filename beginning with exactly `nameHex` lowercase hexadecimal characters. A shape may have a literal suffix. Adding `labelSeparator` requires a bounded ASCII identifier between that separator and the suffix. Require at least one matching file per directory and reject unfamiliar descendants. This checks names only and cannot establish file integrity. Include the tool in the process vetoes. Shared files, partial scans, missing activity evidence and unsupported layouts cannot supply guidance for an added manager. Every cleanup copy requires complete coverage, fresh activity evidence, current conflict checks and an unchanged tree. Added managers require those checks for all copies. The app waits up to two seconds for inventory-backed copies and five seconds for legacy diagnostics. A cancelled or stalled worker cannot publish a late copy. The host admits one inventory worker and one legacy diagnostic worker at a time. Both need the same leases to publish. A stalled activity probe holds neither lease. Inventory copies sample activity again after review and before the final filesystem checks. Activity is a snapshot and cannot predict later starts. The final tree check has a 250 ms budget and holds native change watches until clipboard publication. Inventory-backed commands are withheld above 7,168 objects including the root, files and directories, or sooner for a lower process descriptor limit. A slow store, busy system, extensive conflict boundaries or unavailable watches can still leave inventory as the only supported action.
3. Use the locate and cleanup roles and optionally preview. Each role references a versioned capability. The host accepts a directory query, an optional dry run or size query, and maintenance guidance. Without a preview operation declare inventory. Report only observed size. Every maintenance operation remains manual, skips Trash and requires an exact reported path and explicit acknowledgement. Extension arguments are literal words. Shell syntax, environment assignments, inspection options and native grants are unavailable.
4. Review all command effects, executable name, operands, store ownership and scope. Append an approval with the same ID and the lowercase SHA-256 of the plugin encoded as compact UTF-8 JSON with sorted keys, literal Unicode and unescaped slashes. The separately pinned original approvals bind every original owner, operation, process gate, executable and configuration restriction. Changing that native inspection set requires a separate security review.
5. Add the expected directory, literal commands and disposable relative paths in `files` and `invalidFiles` to [the acceptance fixtures](fixtures/v3/acceptance.json). Reproduce the exact catalog SHA-256 independently and review it as the sole JSON string in [the source approval](../Packages/ThoroughlyCore/Sources/CatalogAnchor/approval.json). This trusted source file is compiled as a literal through a small C target because Swift has no text include. It is never loaded from the bundle or generated from build inputs. Review changes to it like code. Rebuild and verify the packaged resource, Core tests and native bindings.

The historical exclusion keys in [exclusions.json](../Packages/ThoroughlyCore/Sources/CatalogAnchor/exclusions.json) stay independent of catalog availability so settings repair preserves saved exclusions. New managers do not change those keys.

The registry adds enabled extensions with their approval digest inside the existing locked envelope. They do not consume legacy slots. Opening a compatible registry preserves the original bytes. Unknown or changed active approvals block writes. Disabling also withdraws that opt-in from the recovery copy while retaining the previous settings. A registry write pins aliased or unresolved extension paths by ID and revision in both envelopes, even when disabled. Readers missing any required boundary refuse that registry. These pins describe the last write only.

**Supported rollback requires a build that retains every reviewed boundary.** Keep the same reviewed catalog, approvals and reader, including disabled declarations. Use the Direct Dashboard rollback described in [the move contract](../docs/agent/moves.md). Close other copies first. Do not downgrade, withdraw an extension or run a build missing any declaration alongside this catalog. An older reader cannot detect later changes to an alias even if it can read the saved preferences. Registry format compatibility alone does not establish safe rollback. Never repair a registry by removing unknown fields or replaying a receipt.

- `schemaVersion` identifies the document format. `version` tracks one plugin. `minimumHostVersion` records its future minimum reader version. Use three numeric components for both version strings.
- A rule ID is the key in `rules`. Each rule declares discovery, validation, preview, cleanup and impact. Application paths consist of literal components below a named root. Build markers and workspaces allow inspection only.
- Each manager operation declares a capability, version and literal `arguments`. The manual guide displays the detected tool with those arguments and any approved `environment` assignment. Native inspection appends `inspectionOptions` to the same arguments and uses the verified executable and host-controlled environment. Homebrew preview and all cleanup operations remain manual. No command uses shell evaluation or interpolated file paths.
- Get Info shows the reviewed configuration as fields or JSON. Personal plugins open in the editable Form, JSON and YAML editor. Return to Form to validate changes, then test the draft before saving. Cloning a bundled plugin copies compatible fields into an untested personal scanner without command permissions.
- Schema validation alone cannot determine provenance, installation identity, filesystem ownership, eligibility or recovery. Only the exact bundled bytes can identify a native inspection.

### Restricted inspection in Core

The Direct host has three fixed operations. `brew --cache` must report the exact parent of the reviewed downloads folder. `uv cache dir` must report the reviewed default cache. `uv cache size` measures that same directory with offline, configuration-free machine output. Its estimate can omit unreadable data. It conveys no reclaimable byte count or move authority. Custom environments, Homebrew dry runs, pruning and cleanup are outside this interface.

The host checks the [Homebrew 7.0.23 launcher and fast-path scripts](https://github.com/Homebrew/brew/tree/7.0.23), the [uv 0.14.0 macOS wheels](https://pypi.org/project/uv/0.14.0/#files) and three [Homebrew uv bottles](https://formulae.brew.sh/formula/uv) against compiled SHA-256 values. Version labels identify the reviewed profiles. Matching a version or local receipt is insufficient.

| Installation | Required identity |
| --- | --- |
| Homebrew | A single approved launcher and three helper scripts under `/opt/homebrew` or `/usr/local`. The Intel link may point directly to `/usr/local/Homebrew/bin/brew`. |
| Homebrew uv | On Apple Silicon, `/opt/homebrew/bin/uv` must link directly to `/opt/homebrew/Cellar/uv/0.14.0/bin/uv`. The executable must match the Golden Gate, Tahoe or Sequoia bottle. |
| Standalone uv | The original architecture-specific wheel executable checks apply. |

Homebrew can make its `bin` and `Cellar` directories group-writable. The runner accepts mode 0775 with group 80 only on the expected current-user-owned source directories. For every supported installation, including standalone tools, the runner waits for confirmation and then clones the verified files into a new private directory, checks the cloned bytes and launches only from that directory. The worker keeps the copies through exit and both pipe closures. If cloning is unavailable, verification fails or a competing installation exists, inspection stays unavailable. Never request administrator privileges or change installation permissions. The trust boundary includes macOS and the current account.

To review a new bottle, match the [formula API](https://formulae.brew.sh/api/formula/uv.json) and the registry’s platform-specific manifest, verify the compressed layer SHA-256 and hash the exact regular `uv/<version>/bin/uv` member. Review dependencies and the entire launch path before changing pins. Runtime verification is offline.

The app has no inspection button yet. A future review owner must use its scan coordinator’s `inspections` and call `invalidateReview()` before changing the view or dismissing it. Show the installed origin (`installation`), actual launch path (`executable`), profile, exact argument list and cache from `prepare`. Explain the read-only purpose and activity checks. Offer **Run inspection** and **Cancel**. Call `confirm` once with the current selection on explicit approval. Discard stale results.

The activity probes and final tree check have a two-second freshness window. Large or busy caches may therefore remain manual. A failed worker requires a fresh scan after exit. The 15-second caller timeout leaves the worker holding the leases while it drains. No output or approval is saved. Keep UI activation gated on separate macOS tests of real tool behavior, configuration isolation and lock lifetime across parent exit.

The [case table](fixtures/v2/cases.json) gives a fixture name, expected validity and dotted field replacements. Apply each case to a fresh copy. To check it offline from the repository root with an existing Python Draft 2020-12 validator, run the following. The app and Swift tests have no Python dependency.

```sh
python3 - <<'PY'
from pathlib import Path
import json
from jsonschema import Draft202012Validator

root = Path("Plugins/fixtures/v2")
schema = json.loads(Path("Plugins/schema/v2.json").read_bytes())
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema)
catalog = Path("Packages/ThoroughlyCore/Sources/ThoroughlyCore/Plugins/builtin/catalog.json")
def unique(pairs):
    if len(dict(pairs)) != len(pairs):
        raise ValueError("Duplicate key")
    return dict(pairs)

documents = json.loads(catalog.read_bytes(), object_pairs_hook=unique)["plugins"]
current = json.loads(Path("Plugins/schema/v3.json").read_bytes())
Draft202012Validator.check_schema(current)
bundled = Draft202012Validator(current)
for document in documents:
    bundled.validate(document)
bundled.validate(json.loads(Path("Plugins/fixtures/v3/manager.json").read_bytes()))
cases = json.loads((root / "cases.json").read_bytes())
for index, (name, expected, edits) in enumerate(cases):
    example = json.loads((root / (name + ".json")).read_bytes())
    for key, value in edits.items():
        node = example
        *parents, last = key.split(".")
        for parent in parents:
            node = node[parent]
        node[last] = value
    if validator.is_valid(example) != expected:
        raise ValueError((index, name, edits))
print(len(documents), "bundled plugins and", len(cases), "schema cases passed")
PY
```

## Apple Intelligence prompt revisions

The app ships [versioned prompts](../Packages/ThoroughlyCore/Sources/ThoroughlyCore/Intelligence/Prompts/v1.json) for classification, discovery and explanations. Plugins cannot override them. The schema version identifies the resource format. The text version changes independently of the plugin catalog.

When you change the wording, update the text version and the SHA-256 digest in `InsightPrompts`. Review the rendered requests in `VersionedResourcesTests`. Keep substitutions limited to the app’s category and format vocabulary. If verification fails, the on-device provider becomes unavailable. Offline scanning and catalog validation continue independently.

## Plugin labels and licensing

**Built-in** is reserved for reviewed apps included with macOS. **Thoroughly** identifies project rules for optional apps and tools, including Xcode and Steam. **Community** identifies catalog contributions. **Personal** identifies your own or imported plugins. Labels and list visibility never authorize a move.

Bundled rules, schemas, templates and accepted community rules in this repository use the [Apache License 2.0](../LICENSE). Creating, importing or exporting a personal plugin does not submit it to the project or change its license. See [community contributions](CONTRIBUTING.md).

## V1 bounds and meaning

- UTF-8 JSON, 1–65,536 bytes. Supply exactly one object. Keys are unique after JSON escape decoding. Unknown fields, nulls, booleans, fractional numbers, negatives and exponents are unsupported. Use schema version 1 and a separate three-part numeric plugin version.
- Supply 1–32 rules with unique IDs, each with 1–12 literal components under the exact app-specific user cache folder, 1–16 unique ASCII alphanumeric extensions and a minimum age of 1–365 elapsed 24-hour periods. Files must be direct children. Creation, content modification and inode change times must all meet the minimum age at scan time. This excludes fresh copies with preserved dates and files with recent metadata changes. Missing creation or change times exclude the file. The shorthand `*.render` appears only in explanations. The JSON contains `render`. Extension matching preserves case.
- V1 folder names allow letters, marks, numbers, spaces, underscores, dots and hyphens. Each component is at most 255 UTF-8 bytes. Leading dots, outer spaces, trailing dots and ambiguous case, width or Unicode normalization collisions are rejected. No arbitrary paths, patterns, URLs or substitutions.
- Use plain descriptions of 1–280 characters for the name, label, purpose and impact. The conservative vocabulary in `PluginValidator.prose` also applies to optional guidance. Use letters, numbers and ordinary sentence punctuation. Do not include links, markup, requests for permissions, instructions or promises of safety. The inspector keeps native notes and locks separate. Unverified descriptions cannot establish purpose or authorize cleanup.
- Optional inclusive bounds use one to three numeric components in `minimumOS`, `maximumOS`, `application.minimumVersion` and `application.maximumVersion`. No leading zeros except zero itself. Each component is at most nine digits. Unknown installed versions remain review-only.
- Discovery saves `standard` rules. For JSON imports, `hybrid` adds an optional `explain` or `classify` task and `intelligent` permits `discover` only. Both require an `intelligence` object with `task`, `instructionID` equal to the task plus `-v1` and `signals` containing one or more distinct values from `age`, `size` and `type`. The YAML editor supports standard rules only.
- All matches come from the validated literal rules with or without consent. An optional task sees at most its declared subset, omitting unavailable measurements. Guidance cannot become a prompt or add a task. The host only compares paired categories and offers names for verified patterns in native Discovery. No model can change a rule, start an action or authorize cleanup.

## Native ownership

`RuleResolver.preview` requires a host-confirmed local application and literal bundle identifier. It reads bounded metadata and checks the selected app again before returning. Missing evidence, incomplete traversal and changed or linked objects fail closed. `PersonalMatch` has no selection or move interface. Supply all native restrictions for overlap labels. Every result remains locked, including a file that looks like cache data.

The [bundled declarations](../Packages/ThoroughlyCore/Sources/ThoroughlyCore/Plugins/builtin/catalog.json) live under the Core target so SwiftPM can copy them directly. They have a private profile. Only reviewed bytes matching the compiled SHA-256 pin reach the adapter table. Every change requires parity tests, review and a new pin. Process gates, ownership, payloads, cooldowns, dynamic workspaces and leftovers stay native. Both scan modes and dispatch require a valid catalog. Restore a compatible reviewed app if the resource is missing. Store preview reads only the two informational examples and keeps scanning and cleanup locked.

## Authoring offline

### Discovery bounds

In the Direct build, `DiscoveryCoordinator` checks the selected app’s current bundle metadata against its unique local registration. Missing inventory, competing copies and running helpers can block discovery. It reads direct children of immediate folders under `~/Library/Caches/<bundleID>` and direct metadata in `~/Library/Application Support/<bundleID>/Recovery`. It skips nested contents. The 4,096-entry limit covers the whole discovery. Incomplete evidence fails closed.

`DiscoveryScope` keeps file identities and a generation in memory. Only exact `RenderPreviews` with direct `.render` files and `Thumbnails` with direct `.heic` files qualify. Mixed, empty, nested and protected layouts stay locked. These are conservative scan patterns and carry no evidence of independent removal safety.

`DiscoveryDraft` owns the sheet selection. `PluginDraftBuilder` binds the selected scope to a standard document and pins the folder and extension choices through Test Rule and Save Plugin. The store checks the same evidence again at publication. Changes require a fresh discovery. Existing personal rules remain editable and independently controlled in Cleaning Plugins. Protected files matching a personal extension remain preview exceptions and are excluded from the scan list.

### Manual rules

Use **Cleaning Plugins** in the toolbar or Settings. Import a UTF-8 JSON file or start in Form. Select the matching app yourself. Enter cache subfolders relative to its bundle identifier, using slashes between literal components. Separate extensions with commas. Review the exact subfolders before **Test Rule**. A zero-match test is valid. A missing or unreadable folder is an error. Preview reports file lengths. The main scan estimates allocated disk space. No preview can request a move.

You can open **YAML** on an unfinished standard draft and switch back to **Form** without changes. If you edit the template, complete all required fields before returning to **Form**. Validation errors appear at the bottom of the window and leave your text in place. This is a restricted, line-oriented template. Use these exact keys in this order, spaces as shown, one assignment per line, double-quoted strings, decimal integers and inline lists of quoted strings. Repeat the entire indented rule block for additional folders. Optional quoted minimumOS then maximumOS follow mode. Optional quoted minimumVersion then maximumVersion follow bundleID at the same indentation as bundleID. The template excludes escapes, tabs, blank lines, comments, additional documents, anchors, tags, aliases, merge keys, interpolation and other YAML features.

```yaml
schemaVersion: 1
id: "personal.paperstudio"
version: "1.0.0"
name: "Paper Studio"
mode: "standard"
application:
  bundleID: "com.paperstudio.mac"
rules:
  - id: "pages"
    label: "Page thumbnails"
    purpose: "Stores small previews of pages."
    impact: "Previews may take longer to appear."
    root: "userCaches"
    components: ["Thumbnails"]
    extensions: ["heic"]
    minimumAgeDays: 30
```

The original six-line sample with app, rule, root, folder and minimumAgeDays after schemaVersion opens only as an incomplete draft. The first folder component must be the matching app ID. Choose the installed app, verify the exact path and enter extensions. Export JSON from a personal plugin’s details. The exported document excludes local app paths, settings and results.

## Trust and updates

The app verifies its bundled catalog against the version it was built to use. Personal plugins can identify files for review. They cannot execute code, request access, enable AI or permit a move. Inspect a plugin’s app identity, folder, extensions and likely impact before saving it. Its author’s explanation can be wrong.

The Direct build ships without a community catalog client. The Store preview accepts bundled descriptions only. The [community workflow](CONTRIBUTING.md) describes the separate signed-catalog tests and publication requirements. An exported contribution is a local file. Sharing it is a separate decision.

In builds with the test catalog, a signed revision still needs review. Failed downloads may leave an older catalog visible. Revocations still apply. Do not replace the catalog history with an older copy to undo a revocation.

## Storage and recovery

The Direct app keeps its registry in the private com.prgrnnr.Thoroughly.Plugins directory under user Application Support. Format 1 stores local rules. Format 2 includes a verified catalog and requires a compatible reader and trust history. Both allow up to 64 installed entries including bundled declarations. The host pins each active revision. Saves validate the staged bytes before atomic publication. A separate previous snapshot can contain removed configurations. Interrupted writes may leave private staging files.

The MobileBuildMCP switch uses no installed entry slot. The default keeps the original registry encoding. Disabling the plugin saves an optional `workspaceDisabled` flag. Keep a reader that understands this flag when rolling back discovery. Older builds can reject both the active and previous registry after two saves. Preserve both files and use a compatible build.

The first change preserves the prior bundled-only configuration before publishing. Losing the active file after that point pauses scanning and editing, including after an interrupted first save. Dropping an application filters personal results to its exact verified installation.

Edits require the same plugin and application identifiers and a higher three-part version. Disabled entries stay disabled after editing. **Review Previous…** opens the prior accepted content as a new draft for testing and explicit approval. Removing a plugin only removes its active configuration. Cache files and move receipts remain untouched.

If validation fails, the manager can display the last compatible snapshot or bundled entries read-only. Scanning and changes pause. Close other instances, check disk space and [preserve the complete registry and trust records](../docs/recovery.md). Avoid using an earlier build that ignores plugin restrictions for cleanup. No rollback grants permission to move files.
