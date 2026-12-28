---
name: thoroughly-ship
description: Use for authorized Thoroughly commits, pushes, PR creation or updates, and release candidate checks.
---

# Thoroughly shipping

1. Confirm the authorized action. Follow [shipping](../../../docs/agent/shipping.md) for branch and commit conventions. Verify the exact base, tree, file inventory, public identities and [review receipts](../../../docs/agent/validation.md). Stop at the pushed head for branch-only requests.
2. For a PR, reuse the existing one when present and follow the [template](../../../.github/pull_request_template.md). Before creation or a title edit, run the [title check](../../../docs/agent/shipping.md#pull-request-titles) and send the identical value. Preserve the title on unrelated updates.
3. Verify the exact saved title, refs, revisions and requested metadata. Read back ambiguous writes before any retry. Report mismatches and unmet proof.
4. For distribution, check the packaged app, permissions, recovery impact and distribution lane. Merge and release publication each require explicit authority.
