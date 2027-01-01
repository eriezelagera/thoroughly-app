# Recover after an interruption

**Start with the Direct app you used for cleanup.** Reopen it and keep the receipt. If the receipt is already on screen and saving failed, leave the window open while checking Finder. Do not start another cleanup to see what happened.

## Check each path

| Receipt | What to do |
| --- | --- |
| Moved to Trash | Check the returned Trash location and the original path. If you need the item back and the original is absent, use **Put Back** in Finder when available. |
| Move unconfirmed | Inspect both locations. The app may have stopped between the move and saving its result. Keep the receipt until you resolve the discrepancy. |
| Skipped | Check the reason. Leave the folder in place if its identity, access or activity changed. |
| Not started | No move started for this item in the recorded batch. A future attempt requires a new scan and review. |

If the app recreated a folder, compare both copies before restoring. Never overwrite a replacement. If neither copy is present, keep the recovery information and check a trusted backup. Restoring an older app cannot bring back a file.

Use **Keep receipt** to return later through **Last receipt**. Dismissing removes the recovery details. It does not undo or repeat a move. If the receipt cannot be read, preserve the entire `~/.thoroughly/` directory, including interrupted writes. Close other copies of Direct, check free space and reopen the same compatible build. Leave cleanup paused if the problem remains.

## Recover settings or roll back

1. Resolve file outcomes first. Keep the latest receipt separate from older backups. Quit all instances before making a backup of the private state.
2. The first v1 build starts with fresh plugin settings. It leaves the pre-release `com.prgrnnr.Thoroughly.Plugins` directory untouched. Do not merge those registries. In `~/Library/Application Support/`, preserve the entire `com.prgrnnr.Thoroughly.Plugins.v1` directory, including its previous snapshot. Preserve `com.prgrnnr.Thoroughly.Catalog` if present, including pending records. Protect copies as private data. Do not edit the registry, discard a damaged file or promote a temporary file by hand.
3. If plugin storage is read-only, reopen the compatible Direct build after checking free space. A fallback list cannot confirm that all your rules loaded. If ordinary personal settings are damaged, restore only a known compatible backup with the app closed and the original retained. If catalog history is involved or compatibility is unclear, keep the current records intact and seek help.
4. For a single personal rule, use **Review Previous…** if offered, test the draft and review it before saving. For an app rollback, use a previous Direct build only if it understands the state and enforces the same protections. Keep unsupported features disabled. The Store preview cannot recover a Direct receipt.

For help, share only the build, macOS version and a redacted description of the failure. See the [privacy guide](privacy.md) and [security reporting instructions](../SECURITY.md).
