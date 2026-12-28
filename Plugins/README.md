# Personal rule contract v1

Start with [Paper Studio](templates/personal.json). The Direct app also accepts local standard plugins. The sample needs a matching installed app. Optional on-device tasks require separate consent. [Community templates](CONTRIBUTING.md) can be prepared offline. Online distribution is disabled.

[The schema](schema/v1.json) describes the JSON structure. Core’s `PluginValidator.personal` is authoritative. A caller keeps the original bytes inactive on failure and shows the returned field and reason. No activation occurs while decoding. The [negative corpus](fixtures/) covers unsupported versions, claimed provenance, escaped duplicate keys and traversal. Run `swift test --package-path Packages/ThoroughlyCore --filter PluginContractTests` from the repository root.

## Plugin labels and licensing

**Built-in** is reserved for reviewed apps included with macOS. **Thoroughly** identifies project rules for optional apps and tools, including Xcode and Steam. **Community** identifies catalog contributions. **Personal** identifies your own or imported plugins. Labels and list visibility never authorize a move.

Bundled rules, schemas, templates and accepted community rules in this repository use the [Apache License 2.0](../LICENSE). Creating, importing or exporting a personal plugin does not submit it to the project or change its license. See [community contributions](CONTRIBUTING.md).

## Bounds and meaning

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

The first change preserves the prior bundled-only configuration before publishing. Losing the active file after that point pauses scanning and editing, including after an interrupted first save. Dropping an application filters personal results to its exact verified installation.

Edits require the same plugin and application identifiers and a higher three-part version. Disabled entries stay disabled after editing. **Review Previous…** opens the prior accepted content as a new draft for testing and explicit approval. Removing a plugin only removes its active configuration. Cache files and move receipts remain untouched.

If validation fails, the manager can display the last compatible snapshot or bundled entries read-only. Scanning and changes pause. Close other instances, check disk space and [preserve the complete registry and trust records](../docs/recovery.md). Avoid using an earlier build that ignores plugin restrictions for cleanup. No rollback grants permission to move files.
