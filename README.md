<p align="center">
  <img src="Resources/Thoroughly.png" width="112" height="112" alt="Thoroughly app icon">
</p>

<h1 align="center">Thoroughly</h1>

<p align="center">
  <a href="https://github.com/eriezelagera/thoroughly-app/actions/workflows/ci.yml"><img src="https://github.com/eriezelagera/thoroughly-app/actions/workflows/ci.yml/badge.svg?branch=main" alt="macOS CI on main"></a>
</p>

<p align="center">
  <strong>A privacy-first Mac cleaner with on-device AI and customizable plugins.</strong>
</p>

<p align="center">
  <a href="#build-from-source"><img src="https://img.shields.io/badge/macOS-14%2B-333333" alt="macOS 14+"></a>
  <a href="#build-from-source"><img src="https://img.shields.io/badge/Xcode-16%2B-147EFB" alt="Xcode 16+"></a>
  <a href="#build-from-source"><img src="https://img.shields.io/badge/Swift-6-E34C26" alt="Swift 6"></a>
  <img src="https://img.shields.io/badge/SwiftUI-136CB2" alt="SwiftUI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache%202.0-257A50" alt="Apache License 2.0"></a>
</p>

Thoroughly is an open-source macOS app that helps you decide which caches to keep. Discover where an app stores previews, ask what they’re for, and create a plugin to flag old ones on your next scan.

**Your scans stay on your Mac.** Scanning, app discovery and cleanup work offline. AI is off by default. When you ask for help, the model runs on your Mac without seeing file names, paths or contents.

**You choose what moves.** Every scan starts with nothing selected. Review the exact folders and confirm before Thoroughly moves anything to the Trash.

[Get Thoroughly](#get-thoroughly) · [Build from source](#build-from-source) · [Try a scan](#try-a-scan) · [Privacy](#what-stays-on-your-mac) · [Contribute](CONTRIBUTING.md)

## Get Thoroughly

Check [GitHub Releases](https://github.com/eriezelagera/thoroughly-app/releases) for official Mac downloads. If there’s no release with an app ZIP yet, [build from source](#build-from-source). GitHub’s automatic source archives contain code, not an installable app.

For a published version, download the universal macOS ZIP and its matching `.zip.sha256` file. Follow the [verification and installation steps](docs/channels.md#install-a-direct-release) before opening the app. Updates are manual.

## Understand a cache with on-device AI

Open a group or folder summary and choose **Explain** beside the category or app you’re curious about. For example, **Explain Website Cache** covers the visible website cache results. Each explanation uses only the facts all included rules allow. If the types disagree, Thoroughly won’t assume they share a purpose.

For a file inside a supported cache folder, open its context menu and choose **Get Info…**, then **Explain this result**. The file view uses the scan’s existing evidence. Only the whole folder can be selected. Available actions depend on the rule.

To opt in, choose **Set Up On-Device AI…** in Settings or **About on-device AI** on a result. Thoroughly uses Apple’s Foundation Models framework. You’ll need macOS 26 or later, a compatible Mac, a supported language and Apple Intelligence enabled with the model ready.

For supported results, **Explain** asks the on-device model to write two short English sentences about likely purpose and what may take longer to reload. Thoroughly checks the wording against the result category. Built-in explanations remain available when AI is off, unavailable or unable to provide a usable answer.

The model receives categories, approximate sizes and time since modification. For built-in results, Explain can also include an approximate file count and recognized formats such as compiler modules or headers. Web caches with opaque filenames get a general explanation about page resources. Names, app identifiers, plugin text, paths and contents stay out. There’s no cloud fallback. If you enabled AI before these extra details were introduced, you’ll need to opt in again.

Get Info shows three separate results. **Match confidence** describes how well the evidence fits a rule. Thoroughly can recognize the Chromium cache layout in Codex and Steam from the folder structure, index files and cache entry names. **Cleanup eligibility** shows whether you can review the item for cleanup or why it’s locked. **Scan coverage** shows whether the scan finished with gaps. A protected cache can have a high match even during a partial scan.

Possible leftovers and plugin observations have limited evidence. Missing information can leave the match unknown. Optional on-device explanations show the evidence for a type suggestion separately. AI can make mistakes, and a modification date alone can’t tell you when you last used a file. AI can’t change rules, select files or authorize cleanup.

## Customize your cleaning plugins

[Browse bundled plugins](Plugins/builtin/) · [Create a plugin](Plugins/README.md#create-your-first-plugin) · [Contribute](Plugins/CONTRIBUTING.md) · [Plugin Specification v1](Plugins/schema/v1.json)

Open **Cleaning Plugins** in the Direct app. Under **Installed**, expand an app to see what each bundled rule looks for. Turn individual rules on or off, search by app or rule name, or choose **Show all plugins** to include undetected apps and command-line tools. Disabling a rule hides its results and keeps its protections in place.

You can create a personal plugin without writing code. Suppose an app caches HEIC previews in a `Thumbnails` folder. Here’s how to flag previews that have gone at least 30 days without a copy, edit or metadata change.

1. Choose **Add Plugin…** and select the installed app.
2. Enter `Thumbnails` as the cache subfolder, `heic` as the extension and `30` as the minimum age in days.
3. Choose **Test Rule** to inspect the exact folders, matching files and possible impact. Test again after any edit.
4. Choose **Save Plugin**, then run **Scan My Mac** to see matches.

**Personal plugins are for inspection only.** Their results stay locked. Only eligible folders that pass Thoroughly’s built-in checks can enter your cleanup review.

## Discover how an app uses storage

Can’t find a plugin for an app? Open **Cleaning Plugins** and choose **Discover App…**, or drop the app onto Thoroughly and select that option. Choose **Discover Files** to verify the app and inspect its cache and recovery metadata locally. Expand a finding to compare file sizes, disk space used and time since modification.

Discovery can turn two verified layouts into personal rules today. It recognizes `.heic` files directly inside `Thumbnails` and `.render` files directly inside `RenderPreviews`. Mixed or nested layouts, recovery drafts and protected items stay locked.

With AI enabled, expand a finding and choose **Explore patterns** to compare two verified categories when available. **Use name in draft** copies an editable suggestion.

To turn a pattern into a rule, select it, set a minimum age of 1–365 days, check how many direct files meet both date checks and choose **Create Plugin…**. Review the draft, then choose **Test Rule** and **Save Plugin**.

## What stays on your Mac

Thoroughly runs under your account without administrator access, a privileged helper or Full Disk Access. It checks known locations and looks for signs of active use in running processes and open files. It doesn’t scan the entire disk or uninstall apps.

- **Folder access** lets Thoroughly inspect the exact folder you choose. You can decline a [macOS access request](https://support.apple.com/en-us/149699) and keep reviewing other results. Unreadable folders may be locked or absent.
- **AI preferences** record your opt-in. **Turn Off AI** clears current answers. Names you’ve already accepted into a draft remain editable.
- **Plugin settings** stay in Application Support with app locations and previous revisions. Thoroughly saves no cleanup selections or folder grants there.
- **Cleanup receipts** keep paths and move outcomes in `~/.thoroughly/` until you dismiss them. If saving fails, moves stop. Keep the details on screen until you’ve checked Finder.

Read the [privacy guide](docs/privacy.md) before sharing a plugin, screenshot or issue report.

## Try a scan

After [building the Direct app](#build-from-source), drop **Xcode** onto the window and choose **Scan and Filter** to inspect supported build caches. Try **Steam** for web caches. Expand a category, open the info button and choose **Show in Finder**. You can stop there without moving anything.

| Start with | What you’ll see |
| --- | --- |
| **Scan My Mac** | Supported app and developer caches, enabled plugin matches and possible app leftovers in one review. |
| **Cleaning Plugins → Discover App…** | Inspect an installed app and preview age-based rules for supported file patterns. |
| **Scan and Filter** | Results matching a dropped app or folder. Thoroughly still checks other locations for conflicts. Dropping a folder only prepares a filter. |

**Caches** includes older cache versions of installed apps. **App Leftovers** lists possible traces of missing apps and protected data from previous versions. An app on a disconnected drive may look missing. Search and grouping apply across both sections. Each file’s disk space counts once.

The catalog includes selected caches for npm, npx, pip, Gradle, Homebrew, Steam, JetBrains Air, Codex and Xcode. The uv cache is review-only. Dropping IntelliJ IDEA or Android Studio filters for Gradle caches.

Use **Command-F** to find files inside a result. The current catalog moves whole folders only. Clear the search to select an eligible folder. Removing one child in final review drops the entire folder from the plan. The [isolated Safari sample](TestSupport/Fixtures/README.md) demonstrates individual file selection with generated data only.

## Exclude results

Clear your selection, then Control-click an app group or folder to exclude it. For a pattern, choose **New Exclusion…** in results. A filename such as `*.webp` matches anywhere. A full path such as `*/Images/*` matches the entire path. Matching ignores case and `*` can span folders. The preview checks all results in this scan, including hidden rows. An app group rule covers every result with that group name.

Saving or removing an exclusion clears the scan. On the next scan, matches stay locked under **Excluded**. One matching child protects the entire cleanup folder. Thoroughly still scans metadata to check for matches. Manage these rules and the separate scan location switches in **Settings → Excluded locations**.

## Review and recover

If Thoroughly stopped during cleanup, [check the receipt and both locations in Finder](docs/recovery.md) before doing anything else. A failed move can leave the outcome unconfirmed.

In **Settings → Hotkeys**, click a shortcut or **Record Shortcut** and press the keys you want. Press **Esc** to cancel or click **×** to clear a shortcut. To swap two keys, free one first. **Restore Defaults** resets only the shortcuts.

Use **⌘Return** to scan from Home or open Review with your selection. Click anywhere on an expandable row to open or close it. Checkboxes and info buttons work independently. **⌘1**, **⌘2** and **⌘3** switch between app, type and location. **⇧⌘F** clears the search and resets the filter to All Items.

**Select All** (**⌘A**) adds eligible results that match the current filters. In the search field, **⌘A** selects text. **Clear** (**⇧⌘A**) deselects everything, including hidden results. A partial scan disables Select All. Moving anything to Trash still requires explicit confirmation.

1. **Inspect.** Switch between **By App**, **By Type** and **By Location** in the toolbar. Search by name or path. Open the info button on a group or folder to review the matching paths, sizes, confidence and locked items. Control-click an entry and choose **Get Info** for the same details.
2. **Select.** A group checkbox selects only available targets matching the current filter. Partial scans disable group selection. The footer counts files, bytes and hidden targets. Changing views preserves your choices. A new scan or returning to the drop view clears them.
3. **Review.** Choose **Review…** to see every selected path, including rows hidden by filters. Cancel to revise the list or confirm **Move to Trash**. Thoroughly repeats its safety checks before each move.
4. **Check the receipt.** Closing the window asks Thoroughly to stop remaining moves. A move already in progress may finish. The receipt shows what moved, what was skipped and why, and what never started. If a move is unconfirmed, check both the original folder and Trash in Finder. Use **Put Back** only if the original is missing. Compare any recreated folder before restoring.
5. **Keep or dismiss.** **Keep receipt** lets you return through **Last receipt**. An outstanding receipt reopens at launch. Thoroughly never retries it automatically. Dismiss it explicitly before starting another cleanup. Dismissal removes only the receipt.

> [!NOTE]
> Thoroughly never empties the Trash. Moving files there usually won’t free space on the same volume until the Trash is emptied. Sizes are estimates based on allocated disk blocks.

### Why some results are locked

A missing app or an older version is a reason to investigate. It doesn’t prove that the files are disposable.

- **App Leftovers** compares app identifiers and versions against installed, registered and running apps. Only candidate cache folders unchanged for at least 30 days can qualify. Preferences, support data, logs, saved state and JetBrains Local History stay protected. To avoid flagging protected app data, the leftover scan skips identifiers containing `home`, regardless of case. This can also hide unrelated apps.
- **Developer caches** have additional safeguards. Managed build workspaces stay review-only even after the 72-hour activity window. Simulator data, test results and build products are outside the cleanup catalog.
- **Before a move**, Thoroughly checks for ownership problems, links, protected file types and signs of active use. It rechecks each folder’s metadata against the scan and skips changed folders.

Shared temporary locations cannot be moved. Recognized temporary build layouts can block a conflicting move without appearing as results. If Thoroughly cannot verify active processes or open files, it disables moves. The final check and the macOS Trash operation are separate steps. A folder can change between them. An app on an unmounted drive can look absent, and a process can start after the activity check. When in doubt, leave the folder unchecked.

### File access on demand

If a scan cannot inspect a folder, you can keep reviewing the other results.

| Status | What it means | What you can do |
| --- | --- | --- |
| **Protected** | A safety rule excludes this item. | Inspect the reason. Granting more access won’t unlock it. |
| **Access needed** | macOS restricts access to this location. | Choose **Grant Access** where available or skip the folder. |
| **In use** | An app or build is using the item. | Close the app or wait for the build to finish, then rescan. |

**Grant Access** appears only when Thoroughly can identify a supported folder safely. Choose that exact folder for a new, unselected inspection. You can cancel or skip. Thoroughly keeps no saved folder grant. macOS controls its own permissions. Any move still requires review and confirmation.

## Manage and share plugins

Click a bundled app’s name to show or hide its rules. The app’s info button summarizes each rule and whether it’s enabled. Control-click a rule and choose **Get Info** for details.

In **Browse**, use the switch beside a bundled app to change all its rules together, even when searching for one rule. If only some rules are on, the first click turns them all on. Expand the app to change just one rule.

**Add Plugin…** opens an editor sheet. Test the rule and review the preview before saving. Cancel closes the sheet without saving.

Plugins describe matching rules without running scripts. You can edit, disable or remove a personal plugin without touching its cache. Changing plugin settings clears the current review. You can review a previous revision and save it as a new version.

**Browse** shows bundled rules offline. Community downloads are disabled. You can import and export local JSON files. **Export JSON…** retains personal rule fields, so review the file before sharing it. **Contribute…** creates a [fictional template](Plugins/CONTRIBUTING.md) that keeps the rule count and minimum ages. Neither action uploads anything.

See the [plugin guide](Plugins/README.md) for the JSON format, optional YAML editor, [trust and recovery](Plugins/README.md#trust-and-updates).

## Build from source

Use Xcode 16 or newer with Swift 6. The app runs on macOS 14 or later. To include on-device AI, build with Swift 6.2 or later and an SDK that includes Foundation Models.

Open [Thoroughly.xcodeproj](Thoroughly.xcodeproj), choose **Thoroughly** (Direct) and run on **My Mac**. The app links a local package and uses Apple frameworks. Local builds use ad hoc signing. You don’t need a development team, a paid membership, secrets or external packages.

From a checkout you can also run these commands offline.

```sh
env -u THOROUGHLY_TRASH_TEST -u THOROUGHLY_ACTIVITY_TEST -u THOROUGHLY_SYNTHETIC_AFM \
  swift test --package-path Packages/ThoroughlyCore
./Build.command --build-only
open dist/Thoroughly.app
```

Run `./Build.command` to build and launch in one step. It keeps an existing build in a unique staging folder under `dist`. The script disables code coverage for the Direct Release build and checks the executable before replacing a previous build. Test coverage settings stay separate. Use the [isolated fixture](TestSupport/Fixtures/README.md) for development scans.

**Updating a local build?** Keep the previous Direct app and a compatible backup of its state. Check any outstanding receipt first. The build script stages a local app without an installer or automatic updater. It does not migrate your settings to a different channel. These builds have no distribution approval.

**Thoroughly-Store** is a locked sandbox preview with its own identity. Keep your original Direct app for receipt recovery. See the [channel notes](docs/channels.md).

## Project structure

| Location | Contents |
| --- | --- |
| [Thoroughly](Thoroughly/) | SwiftUI macOS app |
| [Plugins](Plugins/) | Bundled plugin files, v1 schema and starter template |
| [ThoroughlyCore](Packages/ThoroughlyCore/) | Swift package for scanning, policy and recovery, with [Core tests](Packages/ThoroughlyCore/Tests/) |
| [ThoroughlyTests](ThoroughlyTests/) and [ThoroughlyUITests](ThoroughlyUITests/) | Xcode packaging and UI tests |
| [TestSupport](TestSupport/Fixtures/) | Isolated macOS fixtures |
| [Scripts](Scripts/) | Catalog and release tooling with [Python tests](Scripts/Tests/) |

## Contributing

Found a questionable result or want to add support for another app? See the [contributing guide](CONTRIBUTING.md) for issue reporting, cleanup rule guidelines, a source map and test instructions.

## License

Copyright © Thoroughly contributors.

The app source, ThoroughlyCore, documentation, tests, tooling and repository plugin rules and templates are licensed under the [Apache License 2.0](LICENSE), unless otherwise indicated. You may modify and redistribute the software, including commercially, subject to the license. Include a copy of the license, identify changed files and preserve applicable notices.

The name and icon have [separate branding and artwork terms](BRANDING.md). See [third-party notices](THIRD_PARTY_NOTICES.md) and [contribution terms](CONTRIBUTING.md#contribution-terms).
