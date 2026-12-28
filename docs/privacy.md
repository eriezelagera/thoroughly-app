# What stays on your Mac

Thoroughly works with your ordinary account. You can decline folder access, leave AI off and review supported results offline. A grant, an enabled plugin, an AI request and confirmation of a move are separate choices.

| Feature | Local information |
| --- | --- |
| Scanning | App identities, paths, names, file sizes and timestamps help explain results. The activity check uses process and open-file information to detect conflicts. Search and selection apply to the current review. |
| Exclusions | Local preferences remember the scan locations, app group names, folder paths and patterns you choose. Remove a rule in Settings under Excluded locations. The match preview stays in memory. |
| Folder inspection | You choose an exact folder when offered. A new inspection starts unselected. Direct does not persist a folder grant. Access does not override a protection. |
| Cleanup | A private receipt in `~/.thoroughly/` holds original paths, outcomes and returned Trash locations until dismissal. It contains no file contents. See [recovery](recovery.md). |
| Personal plugins | Application Support holds the approved rule, app location and revision history. A previous snapshot may retain a removed configuration. Removing a plugin leaves its cache and cleanup receipts alone. |
| On-device AI | The app remembers a versioned opt-in. Each request is explicit. Only bounded categories, approximate sizes and modification ages go to Apple Foundation Models on the Mac. There is no cloud fallback. |

**Turn Off AI** clears current answers and prevents a late reply from appearing. Text already accepted into a personal draft remains editable rule text. If the model is unavailable, use the native explanation and review controls.

## Before sharing

The current Direct build has community downloads disabled. Personal imports, exports and contribution templates work locally. **Export JSON…** retains personal rule fields. Read exported files before sharing them. Check the [plugin trust guide](../Plugins/README.md#trust-and-updates) before accepting someone else’s rule.

Keep receipts, plugin directories, logs, screenshots and full paths out of public reports. Share the build, macOS version, status, counts and a redacted description instead. Never supply credentials or grant broader access to troubleshoot a locked result.
