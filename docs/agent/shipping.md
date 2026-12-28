# Local delivery and release

Keep changes local until publication is requested. Never commit directly to main, force-push, merge, change repository visibility or publish artifacts without authority.

## Branches and commits

Use a purpose prefix (`feat/`, `fix/`, `hotfix/`, `chore/` or `release/`) and a short lowercase, hyphenated description, such as `feat/review-window`.

Use [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) for commit subjects and PR titles. Write `<type>[(scope)][!]: <description> 🐈` on one line. Choose a lowercase type such as `feat`, `fix`, `docs`, `test`, `refactor` or `chore`. The scope is optional and lowercase. Mark breaking changes with `!` or a `BREAKING CHANGE:` footer. Use a short imperative description and end with exactly one 🐈.

## Pull request titles

Thoroughly squash-merges PRs. Prepare the title once from the reviewed implementation subject. For several commits, describe the combined outcome. Skip receipt subjects and incidental fixes. For example, use `feat(review): polish the macOS review window and keyboard navigation 🐈`.

1. Before committing, check the subject with the [local checker](../../Scripts/check_pr_title.py). Before creating a PR or editing its title, run the same check on the exact proposed title. Review meaning and imperative wording separately.

   ```sh
   rtk proxy python3 Scripts/check_pr_title.py "$title"
   ```

2. Stop on failure. Pass the checked value unchanged to the [authorized GitHub route](tool-routing.md), including any fallback. Preserve the current title on unrelated updates.
3. Read back the saved title and compare it without trimming or reformatting. Verify the base and head names and revisions, draft state and any requested labels or assignment.

   ```sh
   rtk proxy python3 Scripts/check_pr_title.py "$title" --actual "$saved_title"
   ```

4. On an ambiguous response, look up the PR by repository, head and base before retrying. Resolve mismatches within the authorized scope and verify again before reporting success. If someone else changed the PR, stop and report the conflict.

Run the offline regression tests with `rtk proxy python3 -B -m unittest discover -s Tests/Shipping`.

## Delivery checks

1. Verify the intended base, candidate HEAD, file modes, clean diff checks and complete task-owned file inventory. Review the integrated result including previously untracked paths. Keep unrelated changes untouched.
2. Require the [validation gates](validation.md) for the exact artifact. A regression or missing mandatory receipt closes delivery. Keep blocked work private with rollback and next steps.
3. Reject administrator requirements, privileged helpers, password requests and blanket permission flows. Inspect actual bundle entitlements, executable targets, subprocesses and install instructions. Review denial, busy state and protected data in the applicable signed build.
4. Check the approved icon, bundle identity, minimum OS, architecture coverage and launch away from the source checkout. Confirm the package contains no test fixtures, personal logs, signing secrets or development overrides. Record the artifact digest.
5. Check public rights for code, logo, sample assets and distribution, plus any private project identifiers in rules or fixtures. Never infer an open-source license. Never include another project's policies, private evidence, mockups or third-party icons by default.
6. Ad-hoc signing proves local packaging only. Public binaries require separate identity, notarization, entitlement and install evidence. Keep any store distribution decision separate.

For a rollback preserve local recovery records and approved personal rules. Disable affected behavior when safety is uncertain. A source revert cannot recover a trashed item.
