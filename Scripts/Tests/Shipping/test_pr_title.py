"""Exercise the shipping command without Git or GitHub access."""

from pathlib import Path
import subprocess
import sys
import unittest


CHECK = Path(__file__).resolve().parents[3] / "Scripts" / "check_pr_title.py"
TITLE = "feat(review): polish the macOS review window and keyboard navigation 🐈"


class PullRequestTitleTests(unittest.TestCase):
    def check(self, expected_status, *args):
        result = subprocess.run([sys.executable, str(CHECK), *args], capture_output=True, text=True)
        self.assertEqual(result.returncode, expected_status, result.stderr)
        if expected_status:
            self.assertIn("check_pr_title.py: error:", result.stderr)

    def test_valid_subjects(self):
        for title in (TITLE, "docs: explain recovery 🐈", "fix(review)!: reject stale plans 🐈"):
            with self.subTest(title=title):
                self.check(0, title)

    def test_rejects_free_form_and_malformed_titles(self):
        for title in (
            "Polish the macOS review window and keyboard navigation",
            "polish the window 🐈", "feat(review): polish the window",
            "Feat: polish 🐈", "feat(Review): polish 🐈", "fix:  🐈",
            "fix:  polish 🐈", "fix: polish\nmore 🐈", "fix: polish 🐈\n",
            "fix: polish 🐈 🐈", "fix: polish 😸 🐈", "fix: polish 🐈 later",
        ):
            with self.subTest(title=title):
                self.check(2, title)

    def test_readback_must_match_even_if_both_titles_are_valid(self):
        self.check(0, TITLE, "--actual", TITLE)
        self.check(2, TITLE, "--actual", "feat(review): polish the toolbar 🐈")
        self.check(2, TITLE, "--actual", "")
