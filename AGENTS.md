# Thoroughly contributor instructions

Thoroughly is a native macOS utility for reviewing user-owned caches. The scanner, review UI and Trash operation have different responsibilities. Keep the person using the app in control.

## Start here

1. Read the nearest instructions, current request and [active checkpoint](docs/agent/session-continuity.md) before further discovery. Work on the first unfinished authorized behavior only. Stop at the requested handoff.
2. Follow [planning](docs/agent/planning.md) and [tool routing](docs/agent/tool-routing.md). Inspect the existing decision owner and direct consumers before adding another abstraction.
3. Record [review gates and proof](docs/agent/validation.md) before and after the change. For authorized delivery, follow [shipping](docs/agent/shipping.md). Check [PR titles](docs/agent/shipping.md#pull-request-titles) before creation or a title edit and verify the exact saved value afterward.

## Permanent boundaries

- Administrator-free operation is permanent. Never elevate, request an administrator password, install a privileged helper, recommend running as root or require Full Disk Access. Refuse privileged execution. Keep cleanup limited to validated, current-user-owned targets.
- A folder grant permits inspection only. A plugin proposes candidates. Optional on-device AI may explain them. Only native policy and fresh, explicit review of exact paths can permit a move. None of these decisions implies another.
- Never permanently delete a user file, empty Trash, force-close processes, bypass macOS protections or broaden a target to its parent. Fail closed on changed or incomplete evidence. Preserve recovery paths.
- No real cleanup for development. Use disposable fixtures. Keep private paths, scan results, credentials, receipts and diagnostics outside source control and network requests.
- Local, offline operation must work without AI, a GitHub account or extra permissions. Use Swift 6 and system frameworks, SwiftUI first, narrow AppKit bridges, macOS 14 minimum. No new external dependencies without approval.
- Production features require an implementation request. Treat plans and mockups as design references, never runtime proof. Governance-only work does not change app behavior.

## Local workflows

Open `Thoroughly.xcodeproj` for the app. Use the [ordinary Core test command](CONTRIBUTING.md#run-the-tests) with all live checks disabled. Follow [channel limits](docs/channels.md) and [fixture isolation](Tests/Fixtures/README.md). Keep test helpers outside synchronized production folders.

Use [.agents/skills](.agents/skills) for the current task. Select thoroughly-execution-spec for planning, thoroughly-apple-platform for native UI, thoroughly-data-safety for authority or persistence, thoroughly-risk-review for contextual review and thoroughly-ship for delivery. The independent priority reviewer has a separate [role definition](.codex/agents/priority-reviewer.toml).
