# Thoroughly plugins

A plugin describes what to look for and why it matters. Start with the [Paper Studio template](template.json) to write a rule or [browse the bundled files](builtin/) to see what ships.

## Bundled plugins

| App or tool | Rules | What the plugin looks for |
| --- | ---: | --- |
| [Codex](builtin/codex.json) | 2 | Web and code caches |
| [Gradle](builtin/gradle.json) | 1 | Cached JARs |
| [Homebrew](builtin/homebrew.json) | 1 | Downloads |
| [JetBrains Air](builtin/jetbrains-air.json) | 4 | Downloads, artifacts, code and web caches |
| [MobileBuildMCP](builtin/mobilebuildmcp.json) | 1 | Workspace build caches for inspection |
| [npm](builtin/npm.json) | 1 | Downloaded package data |
| [npx](builtin/npx.json) | 1 | Temporary tool installs |
| [pip](builtin/pip.json) | 1 | Download cache |
| [pnpm](builtin/pnpm.json) | 1 | Shared package store for review |
| [Steam](builtin/steam.json) | 2 | Web and code caches |
| [uv](builtin/uv.json) | 1 | Package cache for review |
| [Xcode](builtin/xcode.json) | 3 | Compiler caches under DerivedData |

## Create your first plugin

1. Copy [template.json](template.json) outside the repository. Give the plugin a unique lowercase ID such as `paper-studio` and enter the installed app’s bundle ID.
2. Set the literal subfolder, extensions and minimum age. The example matches direct children ending in `.render` inside `RenderPreviews` after 30 days. Keep the purpose and impact specific.
3. Check the JSON offline from the repository root. Substitute the path of your copy to check your own rule.

```sh
swift run --package-path Packages/ThoroughlyCore ValidateContribution --personal Plugins/template.json
```

4. In the Direct app, import the JSON in **Cleaning Plugins**, confirm the matching app and test the rule before saving. The example app is fictional. For development, use the [isolated fixture](../TestSupport/Fixtures/README.md).

## Plugin Specification v1

[One schema](schema/v1.json) covers all origins. Each document has `schemaVersion`, `id`, `version`, `name` and `rules`. Increment the three-part plugin version when changing a rule. Keep the schema version at 1.

| Fields | Meaning |
| --- | --- |
| `application`, `mode`, rule list | Literal matches under an app’s cache. Personal and community plugins use this form. |
| `submission` | Additional public attribution and safety examples required for a community proposal. |
| `detection`, `minimumHostVersion`, keyed rules | Resource declarations for reviewed native adapters. Only the installed, verified bundle can supply these capabilities. |

The host determines origin. Copying a file or changing its ID grants no permissions. Personal and community matches stay locked. Native policy and fresh review of exact folders govern every move.

[Prepare a community submission](CONTRIBUTING.md) · [Maintain the bundled catalog](../docs/plugin-catalog.md) · [Recover settings](../docs/recovery.md)

## Plugin labels and licensing

**Built-in** is reserved for reviewed apps included with macOS. **Thoroughly** identifies project rules for optional apps and tools, including Xcode and Steam. **Community** identifies catalog contributions. **Personal** identifies your own or imported plugins. Labels and list visibility never authorize a move.

Bundled rules, schema, template and accepted community rules in this repository use the [Apache License 2.0](../LICENSE). Creating, importing or exporting a personal plugin does not submit it to the project or change its license. See [community contributions](CONTRIBUTING.md).

## Pattern rules

- UTF-8 JSON, 1–65,536 bytes. Supply exactly one object. Keys are unique after JSON escape decoding. Unknown fields, nulls, booleans, fractional numbers, negatives and exponents are unsupported. Use schema version 1 and a separate three-part numeric plugin version.
- Supply 1–32 rules with unique IDs, each with 1–12 literal components under the exact app-specific user cache folder, 1–16 unique ASCII alphanumeric extensions and a minimum age of 1–365 elapsed 24-hour periods. Files must be direct children. Creation, content modification and inode change times must all meet the minimum age at scan time. This excludes fresh copies with preserved dates and files with recent metadata changes. Missing creation or change times exclude the file. The shorthand `*.render` appears only in explanations. The JSON contains `render`. Extension matching preserves case.
- V1 folder names allow letters, marks, numbers, spaces, underscores, dots and hyphens. Each component is at most 255 UTF-8 bytes. Leading dots, outer spaces, trailing dots and ambiguous case, width or Unicode normalization collisions are rejected. No arbitrary paths, patterns, URLs or substitutions.
- Use plain descriptions of 1–280 characters for the name, label, purpose and impact. The conservative vocabulary in `PluginValidator.prose` also applies to optional guidance. Use letters, numbers and ordinary sentence punctuation. Do not include links, markup, requests for permissions, instructions or promises of safety. The inspector keeps native notes and locks separate. Unverified descriptions cannot establish purpose or authorize cleanup.
- Optional inclusive bounds use one to three numeric components in `minimumOS`, `maximumOS`, `application.minimumVersion` and `application.maximumVersion`. No leading zeros except zero itself. Each component is at most nine digits. Unknown installed versions remain review-only.
- Discovery saves `standard` rules. For JSON imports, `hybrid` adds an optional `explain` or `classify` task and `intelligent` permits `discover` only. Both require an `intelligence` object with `task`, `instructionID` equal to the task plus `-v1` and `signals` containing one or more distinct values from `age`, `size` and `type`. The YAML editor supports standard rules only.
- All matches come from the validated literal rules with or without consent. An optional task sees at most its declared subset, omitting unavailable measurements. Guidance cannot become a prompt or add a task. The host only compares paired categories and offers names for verified patterns in native Discovery. No model can change a rule, start an action or authorize cleanup.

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
id: "paper-studio"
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

## Trust and updates

The app verifies its bundled catalog against the version it was built to use. Personal plugins can identify files for review. They cannot execute code, request access, enable AI or permit a move. Inspect a plugin’s app identity, folder, extensions and likely impact before saving it. Its author’s explanation can be wrong.

The Direct build ships without a community catalog client. The Store preview accepts bundled descriptions only. The [community workflow](../docs/plugin-catalog.md#catalog-contract-for-reviewers) describes the separate signed-catalog tests and publication requirements. An exported contribution is a local file. Sharing it is a separate decision.

In builds with the test catalog, a signed revision still needs review. Failed downloads may leave an older catalog visible. Revocations still apply. Do not replace the catalog history with an older copy to undo a revocation.
