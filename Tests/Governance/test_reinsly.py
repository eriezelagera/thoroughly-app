"""Offline consumer contracts. Installed skill discovery needs a separate host check."""

from pathlib import Path
import re
import tomllib
import unittest


ROOT = Path(__file__).resolve().parents[2]
POLICY = tomllib.loads((ROOT / ".reinsly/config.toml").read_text())
INSTRUCTIONS = (ROOT / "AGENTS.md").read_text()


class ProjectRoutingTests(unittest.TestCase):
    def test_shared_dispatch_has_no_locally_preferred_competitors(self):
        skills = ROOT / ".agents/skills"
        self.assertEqual({p.parent.name for p in skills.glob("*/SKILL.md")}, {"thoroughly-data-safety"})
        routes = {}
        assigned = set()
        for line in INSTRUCTIONS.splitlines():
            if not re.search(r"reinsly(?:-apple)?:", line):
                continue
            cells = line.strip("|").split("|")
            self.assertEqual(len(cells), 2, f"Route outside the owner table: {line}")
            task, owners = map(str.strip, cells)
            self.assertNotIn(task, routes)
            routes[task] = owners
            for skill in owners.split(", "):
                self.assertRegex(skill, r"^`reinsly(?:-apple)?:[a-z-]+`$")
                self.assertNotIn(skill, assigned)
                assigned.add(skill)
        for task, owner in {"Planning": "plan-implementation", "Implementation": "implement-change",
                            "Primary review": "review-code", "Validation": "validate-change",
                            "Naming and delivery preparation": "prepare-delivery",
                            "Resume and handoff": "resume-project-work"}.items():
            self.assertEqual(routes[task], f"`reinsly:{owner}`")

    def test_offline_vetoes_survive_missing_plugins(self):
        for guard in ("Administrator-free operation", "Refuse privileged execution",
                      "fresh, explicit review of exact paths", "Never permanently delete",
                      "Preserve recovery paths", "No real cleanup for development"):
            self.assertIn(guard, INSTRUCTIONS)
        self.assertIn("thoroughly-data-safety/SKILL.md", INSTRUCTIONS)
        self.assertIn("Scripts/check_pr_title.py", (ROOT / "docs/agent/shipping.md").read_text())
        role = tomllib.loads((ROOT / ".codex/agents/priority-reviewer.toml").read_text())
        self.assertEqual((role["model"], role["model_reasoning_effort"]), ("gpt-6.2-sol", "high"))

    def test_no_second_event_or_continuity_owner(self):
        self.assertEqual(POLICY["continuity"]["owner"], "provider")
        self.assertEqual(POLICY["continuity"]["checkpoint_dir"], ".agents/local")
        for event in ("session_start", "pre_tool_use", "post_tool_use", "stop"):
            self.assertIs(POLICY["hooks"][event], False)
        self.assertIs(POLICY["session"]["auto_title"], False)
        self.assertFalse((ROOT / ".codex/hooks.json").exists())
        context = POLICY["tools"]["context"]
        self.assertEqual((context["provider"], context["mode"]), ("context-mode", "preferred"))
        self.assertNotIn("optional_operations", context)

    def test_capture_guard_precedes_checkpoint_access(self):
        self.assertLess(INSTRUCTIONS.index("docs/agent/tool-routing.md"),
                        INSTRUCTIONS.index("docs/agent/session-continuity.md"))
        routing = (ROOT / "docs/agent/tool-routing.md").read_text()
        self.assertIn("Verify capture and replay are off", routing)
        self.assertIn("only sanitized public inputs", routing)

    def test_apple_profile_preserves_local_tool_preferences(self):
        self.assertEqual(POLICY["profiles"], ["apple"])
        for tool, provider in (("shell", "rtk"), ("markdown", "mdq"), ("semantic", "serena")):
            self.assertEqual(POLICY["tools"][tool], {"mode": "preferred", "provider": provider})
        self.assertNotIn("apple_build", POLICY["tools"])

    def test_size_covers_production_and_excludes_fixtures(self):
        size = POLICY["size"]
        self.assertEqual(size["reference"], 500)
        self.assertEqual(set(size["include"]), {
            "Thoroughly/**", "Config/**", "Thoroughly.xcodeproj/project.pbxproj",
            "Packages/ThoroughlyCore/Package.swift", "Packages/ThoroughlyCore/Sources/**",
        })
        self.assertFalse(size.get("exclude"))
