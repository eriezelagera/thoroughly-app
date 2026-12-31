# Inspect temporary files and package caches

Use the Direct app for these checks. You can inspect a result without selecting anything. For an ordinary cache review, start with [Try a scan](../README.md#try-a-scan).

## Inspect temporary files

1. Choose **Temporary Artifacts…** on the welcome screen or from the **File** menu in Review. Opening the sheet leaves your cache selection intact.
2. Choose **Inspect**. Thoroughly checks metadata in your temporary folder twice for Codex naming patterns and Thoroughly test fixtures. The shared check looks only at top-level directory names and metadata. A shared name alone cannot identify the app that created it.
3. Read the coverage for each check. **Partial** means some entries could not be verified. An empty list with incomplete coverage does not establish that the folder is empty. Expand **First check measurements** to compare earlier results when available.
4. Expand a group to see the names. Use the row menu to **Reveal in Finder** or **Copy Path**. Thoroughly checks the item and current access again. If verification fails, inspect again. Switching apps clears the report, including when Finder takes focus.

**Unchanged** means the observed metadata matched across checks. The item may still be in use. **Unmatched** means Thoroughly could not pair the entry across both checks. Logical size can exceed the space allocated on disk, especially for sparse files. Neither number predicts how much space cleanup would free.

There is no selection or Trash action in this report. Closing it clears the results. A path you copied can remain on the clipboard. Treat paths and screenshots as [private information](privacy.md).

If a receipt is outstanding, [review it](recovery.md) before inspecting. If Cleaning Plugins or app discovery is busy, let it finish. Current exclusions and disabled rules can limit the report.

## Check a package manager’s cache location

In scan results, open **Get Info** on a supported package cache. A matching folder layout cannot tell you which installation or custom location your Terminal uses.

1. When **Manage with…** is available, open the sheet for the named tool. Copy the location command and run it in Terminal.
2. Enter the reported path in the sheet. For Homebrew, compare the parent of the downloads folder. If the paths differ, stop and check the tool’s configuration.
3. Read the scope warning. Homebrew maintenance can affect other versions and logs. The uv size check covers the whole cache. A pnpm store can serve several projects. When a preview or size check is available, review it before deciding whether to proceed.

The sheet copies commands for you to run. A package manager’s cleanup can affect files beyond the measured folder and bypasses Thoroughly’s exclusions and Trash recovery. If you choose to run it, scan again afterward.

## Understand a plugin match

**Match confidence** describes how closely the layout fits a rule. A strong match can still be protected or in use. Check the reason in **Get Info** before [reviewing a selection](../README.md#review-and-recover). Search can reveal individual files inside a folder. The production catalog moves whole folders only.

Plugins propose candidates. They cannot change [bundled AI prompts](../Plugins/README.md#apple-intelligence-prompt-revisions) or authorize a move. You can [review and edit rules](../README.md#manage-and-share-plugins) offline with AI turned off.
