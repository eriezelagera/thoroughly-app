# Preparing a community rule

Intentionally submitted community rules follow the [project contribution terms](../CONTRIBUTING.md#contribution-terms) and [Apache License 2.0](../LICENSE). Local drafts, imports and exports stay private unless you choose to share them. A submission still requires rights and safety review.

Online distribution is disabled. Hosting, signing custody and review of a real signed publication are still pending. Never send a plugin, open a pull request or publish any sample automatically.

## Make a local draft

Start with [the fictional template](template.json) or open a personal plugin in Cleaning Plugins and choose **Contribute…**. Only rule count and minimum ages survive this conversion. All names, locations, IDs, extensions, versions, prose and attribution are rebuilt with fictional values. Intelligence tasks and history are dropped. Inspect the exact JSON and choose **Save Template…** in a local folder outside any sync service. Cancel leaves your plugin unchanged. **Export JSON…** saves the original personal rule, which can contain private data.

The generated example uses the same v1 fields with a `submission` object for author, repository source, rationale, exclusions and negative examples. Keep those details public. The validator checks the submission separately from private imports.

1. Work in a clean directory with invented sample files. Replace every placeholder with reviewed public facts. Pick a stable lowercase ID like `paper-studio` with a distinct slug. Increment the three-part version for every change. Keep the app identity fixed. Include a public author alias, repository source, rationale, supported minimum and maximum app and macOS versions, purpose and expected effects for every rule.
2. Use [the v1 schema](schema/v1.json) and [v1 rule limits](README.md). Use only literal public cache folder components of up to 64 ASCII letters, numbers, spaces, underscores or hyphens. Never include a real filename, username, identity, private app, absolute path, project, receipt, log, prompt or executable instruction. Verify that a positive generated sample matches only the described direct children. Keep the fixed negative examples and exclusions unchanged. Recovery, Staging, Drafts and Autosaves must remain protected. Check wrong types, young files, links and nested folders separately.
3. Save compact UTF-8 JSON with sorted keys, literal slashes and no final newline. Canonical byte equality is required. Validate locally from the checkout root.

```sh
swift run --package-path Packages/ThoroughlyCore ValidateContribution Plugins/template.json
env -u THOROUGHLY_TRASH_TEST -u THOROUGHLY_ACTIVITY_TEST -u THOROUGHLY_SYNTHETIC_AFM swift test --package-path Packages/ThoroughlyCore --filter 'ContributionTests|CatalogVerifierTests|CatalogUpdateTests'
```

Substitute your own local file for the sample. The validator should reject `Packages/ThoroughlyCore/Tests/ThoroughlyCoreTests/Fixtures/Plugins/invalid/community-private.json`. It checks the document structure, bounds, exact negative fixture paths and host policy. A person must check that real-world names, provenance, folder meanings and compatibility claims are public and accurate. Save the result locally for review. Submission, human review, signing and distribution are separate decisions.

## Request review

Share only a synthetic example in a rule issue. Include a matching file, a protected lookalike and the expected result of each check. Reviewers follow the [catalog and signing checks](../docs/plugin-catalog.md#catalog-contract-for-reviewers).
