# What stays on your Mac

Thoroughly works with your ordinary account. You can decline folder access, leave AI off and review supported results offline. A grant, an enabled plugin, an AI request and confirmation of a move are separate choices.

| Feature | Local information |
| --- | --- |
| Scanning | App identities, paths, names, file sizes and timestamps help explain results. The activity check uses process and open-file information to detect conflicts. Search and selection apply to the current review. |
| Exclusions | Local preferences remember the scan locations, app group names, folder paths and patterns you choose. Remove a rule in Settings under Excluded locations. The match preview stays in memory. |
| Folder inspection | You choose an exact folder when offered. A new inspection starts unselected. Direct does not persist a folder grant. Access does not override a protection. |
| Cleanup | A private receipt in `~/.thoroughly/` holds original paths, outcomes and returned Trash locations until dismissal. It contains no file contents. See [recovery](recovery.md). |
| Personal plugins | Application Support holds the approved rule, app location and revision history. A previous snapshot may retain a removed configuration. Removing a plugin leaves its cache and cleanup receipts alone. |
| On-device AI | Each request requires a versioned opt-in and an explicit action. Apple Foundation Models receives categories, approximate sizes and modification ages on the Mac. Explain can also use approximate file counts and broad format categories from built-in results. A previous opt-in does not authorize these extra details. There is no cloud fallback. |

**Turn Off AI** clears current answers and prevents a late reply from appearing. Generated explanations are temporary and never become rule text. Discovery’s separate name suggestions remain editable if you accept one into a draft. Native explanations and review controls work without the model.

## Before sharing

The current Direct build has community downloads disabled. Personal imports, exports and contribution templates work locally. **Export JSON…** retains personal rule fields. Read exported files before sharing them. Check the [plugin trust guide](../Plugins/README.md#trust-and-updates) before accepting someone else’s rule.

Keep receipts, plugin directories, logs, screenshots and full paths out of public reports. Share the build, macOS version, status, counts and a redacted description instead. Never supply credentials or grant broader access to troubleshoot a locked result.
