<p align="center">
  <img src="Resources/Thoroughly.png" width="112" height="112" alt="Thoroughly app icon">
</p>

<h1 align="center">Thoroughly</h1>

<p align="center">
  <a href="https://github.com/eriezelagera/thoroughly-app/actions/workflows/ci.yml"><img src="https://github.com/eriezelagera/thoroughly-app/actions/workflows/ci.yml/badge.svg?branch=main" alt="macOS CI on main"></a>
</p>

<p align="center">
  <strong>Your Mac has a junk drawer, too.</strong>
</p>

<p align="center">
  macOS 14+ &nbsp;·&nbsp; Swift 6 &nbsp;·&nbsp; SwiftUI &nbsp;·&nbsp; Local builds
</p>

Some caches speed up tomorrow’s build. Others are still here three years after you uninstalled the app.

Thoroughly is a native macOS app that helps you tell them apart. Open a result to see where it lives, how much space it takes up, when it changed and what you might notice if you remove it.

**Start with a scan. Nothing is selected by default.** You choose individual folders, review the full list and confirm before anything moves to the Trash.

## Try it

For a quick look, drop **Steam** onto the window to find supported web caches, or drop **Xcode** to review supported build caches. Expand the app and category, open the info button and choose **Show in Finder**. You can stop there without changing any files.

| Start with | What Thoroughly checks |
| --- | --- |
| **Scan All Caches** | Known cache locations for supported apps and developer tools. |
| **App Leftovers** | Possible traces of uninstalled apps or older versions, with the reason each match was flagged. |
| **Drop an app or folder** | Prepares a filter without scanning. Choose **Scan and Filter** to check installed apps, caches and leftover locations for conflicts and display only matches. Dropping a folder never adds a cleanup location. |

Thoroughly repeats its safety checks before each move. Closing the window asks Thoroughly to stop remaining moves. A move already underway may finish, so check the receipt when you reopen the window.

Use **Command-F** to search the review list. Searching for a file inside a whole-folder result shows matching paths for inspection. Clear the search to select the whole folder.

The catalog includes selected caches for npm, npx, pip, Gradle, Homebrew, Steam, JetBrains Air, Codex and Xcode. The uv cache is review-only. Dropping IntelliJ IDEA or Android Studio filters for Gradle caches.

Thoroughly scans known locations. It doesn’t uninstall apps or search your entire disk.

## Build from source

Use Xcode with Swift 6 and support for synchronized folders (Xcode 16 or newer). The deployment target is macOS 14. Open [Thoroughly.xcodeproj](Thoroughly.xcodeproj), choose **Thoroughly** and run on **My Mac**. The app links a local package and uses Apple frameworks. Local builds use ad hoc signing. You don’t need a development team, a paid membership, secrets or external packages.

From a checkout you can also run these commands offline.

```sh
env -u THOROUGHLY_TRASH_TEST -u THOROUGHLY_ACTIVITY_TEST -u THOROUGHLY_SYNTHETIC_AFM \
  swift test --package-path Packages/ThoroughlyCore
./Build.command --build-only
open dist/Thoroughly.app
```

Run `./Build.command` to build and launch in one step. It keeps an existing build in a unique staging folder under `dist`. Use the [isolated fixture](Tests/Fixtures/README.md) for development scans.

**Updating a local build?** Keep the previous Direct app and a compatible backup of its state. Check any outstanding receipt first. The build script stages a local app without an installer or automatic updater. It does not migrate your settings to a different channel. These builds have no distribution approval.

**Thoroughly-Store** is a locked sandbox preview with its own identity. Keep your original Direct app for receipt recovery. See the [channel notes](docs/channels.md).

## Review and recover

If Thoroughly stopped during cleanup, [check the receipt and both locations in Finder](docs/recovery.md) before doing anything else.

1. **Inspect.** Results start **By App**. Choose **By Type** or open the filter menu for **By Location**. Search by name or path. Expand a category to inspect its folders and files. The info button explains the rule, impact and any lock.
2. **Select.** A group checkbox selects only available targets matching the current filter. Partial scans disable group selection. The footer counts files, bytes and hidden targets. Changing views preserves your choices. A new scan or returning to the drop view clears them.
3. **Review.** Choose **Review…** to see every selected path, including rows hidden by filters. Cancel to revise the list or confirm **Move to Trash**.
4. **Check the receipt.** You can stop remaining moves. A move already in progress may finish. The receipt shows what moved, what was skipped and why, and what never started. If a move is unconfirmed, check both the original folder and Trash in Finder. Use **Put Back** only if the original is missing. Compare any recreated folder before restoring.
5. **Keep or dismiss.** **Keep receipt** lets you return through **Last receipt**. An outstanding receipt reopens at launch. Thoroughly never retries it automatically. Dismiss it explicitly before starting another cleanup. Dismissal removes only the receipt.

> [!NOTE]
> Thoroughly never empties the Trash. Moving files there usually won’t free space on the same volume until the Trash is emptied. Sizes are estimates based on allocated disk blocks.

## Why some results are locked

A missing app or an older version is a reason to investigate. It doesn’t prove that the files are disposable.

- **App Leftovers** compares app identifiers and versions against installed, registered and running apps. Only candidate cache folders unchanged for at least 30 days can qualify. Preferences, support data, logs, saved state and JetBrains Local History stay protected. To avoid flagging protected app data, the leftover scan skips identifiers containing `home`, regardless of case. This can also hide unrelated apps.
- **Developer caches** have additional safeguards. Managed build workspaces stay review-only even after the 72-hour activity window. Simulator data, test results and build products are outside the cleanup catalog.
- **Before a move**, Thoroughly checks for ownership problems, links, protected file types and signs of active use. It rechecks each folder’s metadata against the scan and skips changed folders.

Shared temporary locations cannot be moved. Recognized temporary build layouts can block a conflicting move without appearing as results. If Thoroughly cannot verify active processes or open files, it disables moves. The final check and the macOS Trash operation are separate steps. A folder can change between them. An app on an unmounted drive can look absent, and a process can start after the activity check. When in doubt, leave the folder unchecked.

## Permissions and privacy

**Thoroughly will always run without administrator access.** It works with your account’s permissions. It never asks for an administrator password, installs a privileged helper or retries a failed move with elevated privileges.

macOS may [ask for access to protected files](https://support.apple.com/en-us/149699). You can decline and keep reviewing other locations. In the current build, an unreadable folder may be locked or missing from the results. A failed system move can leave the outcome unconfirmed.

Scans and review work offline. Thoroughly checks running processes and open files for signs of active work. The community catalog is disabled in this build. [On-device AI](#optional-on-device-ai) is off by default. One private receipt under `~/.thoroughly/` keeps paths and move outcomes until dismissal. If saving fails, moves stop. Keep the details on screen until you have checked Finder. See [what stays on your Mac](docs/privacy.md).

The current catalog offers whole-folder cleanup. Inspecting a file inside a folder never selects it for independent removal. In final review, removing one child drops the whole folder from the plan. The [isolated Safari sample](Tests/Fixtures/README.md) demonstrates individual file selection with generated data only.

### File access on demand

If a scan cannot inspect a folder, you can keep reviewing the other results.

| Status | What it means | What you can do |
| --- | --- | --- |
| **Protected** | A safety rule excludes this item. | Inspect the reason. Granting more access won’t unlock it. |
| **Access needed** | macOS restricts access to this location. | Choose **Grant Access** where available or skip the folder. |
| **In use** | An app or build is using the item. | Close the app or wait for the build to finish, then rescan. |

**Grant Access** appears only when Thoroughly can identify a supported folder safely. Choose that exact folder for a new, unselected inspection. You can cancel or skip. Thoroughly keeps no saved folder grant. macOS controls its own permissions. Any move still requires review and confirmation.

## Cleaning Plugins

Open **Cleaning Plugins** in the toolbar or Settings in the Direct build. Choose **Add Plugin…**, select an installed app and describe one or more subfolders under its user cache. Specify file extensions and a minimum age. **Test Rule** lists the exact folders, matching files, file lengths and possible impact. Review them before choosing **Save Plugin**. A change to the draft requires a new test.

Use **Scan All Caches** to see enabled personal matches. They stay locked. Disabling a bundled rule hides its candidates and keeps its protections. Changing plugin settings clears the current review. You can edit, disable or remove a personal configuration without touching its cache. A previous revision can be reviewed and saved as a new version.

Choose **Contribute…** in a personal plugin’s details to review and save a [fictional community template](Plugins/CONTRIBUTING.md). It keeps the rule count and minimum ages. **Export JSON…** keeps the original personal fields. Browse shows the catalog lock until publication and signing are verified. Nothing is uploaded.

The local [plugin guide](Plugins/README.md) covers JSON, the optional YAML view and recovery. The app keeps plugin settings, installation paths and prior revisions privately in Application Support. It saves no cleanup selection or access grant there.

### Discover an unsupported app

Choose **Discover App…** in the Direct build, or drop an app and choose that option. Choose **Discover Files** to check its identity and inspect folder metadata locally. You can still choose **Scan and Filter** on a drop. Folders and other files remain filters.

Expand a finding to compare file length, allocated space and modification age. The checkboxes choose patterns for future scans. Recovery drafts, unknown layouts and protected items stay locked. If Thoroughly can’t verify the app or folders, skip the app or start a fresh discovery when the problem is resolved.

Select the patterns you want, set the minimum age and choose **Create Plugin…**. Review the descriptions, then **Test Rule** and **Save Plugin**. Run **Scan All Caches** to see the locked matches. Discovery works offline with insights off.

## Optional on-device AI

The Direct app shows scan facts, the rule description and Thoroughly’s decision even with AI off. To opt in, open **About on-device AI** in Settings or a result. Enabling it starts no request. Availability depends on macOS 26 or later, the device, language and Apple Intelligence configuration.

Choose **Explain this result** or **Suggest a type**. In Discovery, expand a verified pattern and choose **Explore patterns**. The available actions depend on the rule. **Use name in draft** accepts only editable text. You still choose every folder and review the rule. AI can make mistakes. Check the facts, including modification time, which doesn’t tell you when a file was last used.

Each request uses Apple Foundation Models on this Mac. Only categories, approximate sizes and modification ages can reach it. Discovery can compare two verified preview categories. Names, app IDs, paths, contents and plugin prose stay out. There is no cloud fallback or model access to files or cleanup. Only the consent version is saved as an app preference. **Turn Off AI** clears current answers. Previously accepted names remain ordinary rule text.

## Plugin trust

The Direct app uses bundled rules and personal plugins offline. **Installed** groups bundled rules by app. Expand an app to switch individual rules on or off, or open their details. Search by app or rule name. A matching rule brings its app and sibling rules into view. Personal and community plugins keep their own controls. Apps with disabled rules stay visible. Choose **Show all plugins** to include undetected apps and command-line tools. This filter only changes the list.

**Browse** includes bundled rules offline. Online community distribution stays locked until the catalog, signing keys and publication process are approved. A contribution template does not grant access or install a plugin. See [how plugin trust and recovery work](Plugins/README.md#trust-and-updates).

## Contributing

Found a questionable result or want to add support for another app? See the [contributing guide](CONTRIBUTING.md) for issue reporting, cleanup rule guidelines, a source map and test instructions.

## License

Copyright © Thoroughly contributors.

The app source, ThoroughlyCore, documentation, tests, tooling and repository plugin rules and templates are licensed under the [Apache License 2.0](LICENSE), unless otherwise indicated. You may modify and redistribute the software, including commercially, subject to the license. Include a copy of the license, identify changed files and preserve applicable notices.

The name and icon have [separate branding and artwork terms](BRANDING.md). See [third-party notices](THIRD_PARTY_NOTICES.md) and [contribution terms](CONTRIBUTING.md#contribution-terms).
