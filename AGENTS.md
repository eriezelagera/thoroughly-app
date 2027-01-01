# Thoroughly contributor instructions

Thoroughly is a native macOS utility for reviewing user-owned caches. The scanner, review UI and Trash operation have different responsibilities. Keep the person using the app in control.

## Start here

1. Read the nearest instructions and current request. Apply the [tool routing and capture rules](docs/agent/tool-routing.md) before opening the [active checkpoint](docs/agent/session-continuity.md). After a fork or workspace switch, repeat this sequence before replying, even read-only. Report access failures and never inherit approval. Work on the first unfinished authorized behavior only. Stop at the requested handoff.
2. Stay in the primary checkout unless another worktree is explicitly authorized. Never clean, stash, reset or rewrite history to manufacture a baseline. Consult the [ownership map](CONTRIBUTING.md#work-on-the-app). Search the entire permitted log range and return only counts and bounded, redacted excerpts.
3. Apply the [review gates](docs/agent/validation.md) before edits and on the final diff. For naming or delivery follow [shipping](docs/agent/shipping.md), including mandatory title checks and readback. Discussion and preparation authorize no writes.

## Permanent boundaries

- Administrator-free operation is permanent. Never elevate, request an administrator password, install a privileged helper, recommend running as root or require Full Disk Access. Refuse privileged execution. Keep cleanup limited to validated, current-user-owned targets.
- A folder grant permits inspection only. A plugin proposes candidates. Optional on-device AI may explain them. Only native policy and fresh, explicit review of exact paths can permit a move. None of these decisions implies another.
- Never permanently delete a user file, empty Trash, force-close processes, bypass macOS protections or broaden a target to its parent. Fail closed on changed or incomplete evidence. Preserve recovery paths.
- No real cleanup for development. Use disposable fixtures. Keep private paths, scan results, credentials, receipts and diagnostics outside source control and network requests.
- Local, offline operation must work without AI, a GitHub account or extra permissions. Use Swift 6 and system frameworks, SwiftUI first, narrow AppKit bridges, macOS 14 minimum. No new external dependencies without approval.
- Production features require an implementation request. Treat plans and mockups as design references, never runtime proof. Governance-only work does not change app behavior.

## Workflow owners

Use the verified marketplace skills explicitly for the applicable step. Reinsly owns the methods. Thoroughly owns permissions, evidence and vetoes even if a plugin is disabled, missing or mismatched. In that case use local commands, report unavailable methods and stop wherever mandatory proof is missing.

| Task | Skill |
| --- | --- |
| Planning | `reinsly:plan-implementation` |
| Implementation | `reinsly:implement-change` |
| Primary review | `reinsly:review-code` |
| Validation | `reinsly:validate-change` |
| Naming and delivery preparation | `reinsly:prepare-delivery` |
| Resume and handoff | `reinsly:resume-project-work` |
| Diagnosis and log comparison | `reinsly:investigate-bug`, `reinsly:compare-log-errors` |
| Target coverage and Swift review | `reinsly-apple:validate-apple-platforms`, `reinsly-apple:review-swift-code` |
| Native builds, tests and runtime | `reinsly-apple:build-apple-app`, `reinsly-apple:run-apple-tests`, `reinsly-apple:debug-apple-runtime` |
| Release assessment | `reinsly-apple:prepare-apple-release` |

For access, eligibility, persistence or recovery apply [thoroughly-data-safety](.agents/skills/thoroughly-data-safety/SKILL.md). Reinsly cleanup covers only its own disposable resources. It has no authority over exclusions, confirmation, Trash, recovery or distribution.

Open `Thoroughly.xcodeproj` for the app. Use the [ordinary Core test command](CONTRIBUTING.md#run-the-tests) with all live checks disabled. Follow [channel limits](docs/channels.md) and [fixture isolation](TestSupport/Fixtures/README.md). Keep test helpers outside synchronized production folders.
